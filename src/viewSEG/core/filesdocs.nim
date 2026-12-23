## What each option of the Files window says about itself: one table that both the
## window's labels and tooltips and the agent's `state` read (`fileList`'s `options`)
## draw from, so the two cannot differ. It gives `OptionDoc` rows, as `optiondocs` does
## for the map.
##
## The window draws `filesLabel` and `filesTip`; `filesDocs` gives the same words, with
## the value now, to the agent. The file row's generic explanation is for the agent.
## Its tooltip describes the individual file. The Treat as and Trace order menus, their
## choices and the long part of the column sort also have explanations for the agent.

import std/[options, os]
import editwait, filekinds, jobs, optiondocs, project, recordingkind, state, traceorder, treatas,
  windowbook
from shortcuts import OpenFolderShortcut, OpenFolderWords
from filefilters import hasFileRows, SweepFilter

export OpenFolderWords

type
  FilesOption* = enum
    ## The Files window's controls that hold an option or do a thing the agent can too.
    foFolder = "folder"
    foDataFolder = "data-folder"
    foOpenFolder = "open-folder"
    foRefresh = "refresh"
    foUp = "up"
    foChooseSystem = "choose-system"
    foFilter = "filter"
    foFollow = "follow"
    foSubfolders = "subfolders"
    foSignatures = "signatures"
    foController = "controller"
    foVibrator = "vibrator"
    foSort = "sort"
    foEnterFolder = "enter-folder"
    foFile = "file"
    foTreat = "treat-as"
    foTreatAutomatic = "treat-as.automatic"
    foShot = "treat-as.shot"
    foContinuous = "treat-as.continuous"
    foSliced = "treat-as.sliced"
    foOrder = "trace-order"
    foOrderAutomatic = "trace-order.automatic"
    foNoGrouping = "trace-order.none"
    foFlag = "trace-order.flag"
    foComponent = "trace-order.component"
    foStation = "trace-order.station"
    foTime = "trace-order.time"
    foCancel = "cancel"
    foWaitCancel = "wait.cancel"
    foRetry = "retry"

const
  FollowWords* = "Follow the latest file"
    ## The action's words, in the menu and on the Files button
  FollowHelp* = "On: each file that appears in the folder listed is shown in the " &
    "plot once it is completely written (its size has stopped changing and it is whole). " &
    "Off: the plot stays on the file you chose; new files are marked in Files."
    ## What Follow the latest file does, in the menu and in Files

  SortTip = "Click to sort by "
  NoSignatureFiles = "The listing holds no signature files"
  RefreshTip = "List the folder again"
  FilterChange = "command \"" & $ckWindows & "\": window \"files\", windowPatch.filter (the" &
    " text, up to " & $FilterBytes & " bytes, or \"\" for every file). Saved in layout.nif." &
    " Requires keep."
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
  of foDataFolder: "Project data folder"
  of foOpenFolder: OpenFolderWords
  of foChooseSystem: "Choose system..."
  of foRefresh: "Refresh"
  of foUp: "Folder above"
  of foController: "Controller"
  of foVibrator: "Vibrator"
  of foSort: "Column sort"
  of foEnterFolder: "Subfolder row"
  of foFile: "File row"
  of foTreat: "Treat as"
  of foOrder: "Trace order"
  of foTreatAutomatic, foOrderAutomatic: "Automatic"
  of foShot: kindTitle(rkShotGather)
  of foContinuous: kindTitle(rkReceiverContinuous)
  of foSliced: kindTitle(rkReceiverSliced)
  of foNoGrouping: "None"
  of foFlag: "By flag"
  of foComponent: "By component"
  of foStation: "By station"
  of foTime: "By time"
  of foCancel, foWaitCancel: "Cancel"
  of foRetry: "Retry"

func upState*(st: AppState): tuple[ok: bool, words: string] =
  ## Whether the folder above can be listed, and the words that say it or why not.
  let folder = st.fileList.folder
  if folder.len == 0: (false, "The list holds chosen files, not a folder")
  elif folder.isRootDir: (false, "The folder is at the top of its drive")
  else: (true, "List the folder above this one")

func onOff(on: bool): string =
  if on: "on" else: "off"

func signatureFilesShown*(listed, hasSignatures: bool): bool =
  ## Whether the Signature files checkbox is drawn. If signatures are off it stays
  ## visible so the user can turn them on again, even in a listing without any.
  hasSignatures or not listed

func filesStar*(st: AppState): OptionDoc =
  ## The project data-folder star, including its checked state and disabled tooltip.
  template list: untyped = st.fileList
  let isData = list.folder.len > 0 and st.project.doc.isDataFolder(st.project.folders, list.folder)
  let why =
    if list.folder.len == 0:
      if list.asked.len > 1: "The list holds chosen files, not a folder" else: "No folder is listed"
    elif isData: ""
    else: st.addFolderRefusal(list.folder)
  let tip = if why.len > 0: why
    elif isData: "Remove this folder from the project's data folders"
    else: "Make this folder a data folder of the project"
  result = OptionDoc(id: "files." & $foDataFolder, label: filesLabel(foDataFolder),
    explain: tip, value: onOff(isData), available: why.len == 0, whyNot: why,
    change: "command \"" & $ckProjectFolder & "\": folderAction (" &
      (if isData: "remove" else: "add") & "), folderPath (the listed folder). Requires keep.")

func filesSortTip*(column: string): string =
  ## The tooltip of a sortable header.
  SortTip & column

func filesTreatCommand*(o: FilesOption; path: string): Command =
  ## The Treat as or Trace order choice for a seismic row, with other choices left as they are.
  result = Command(kind: ckTreatAs, treatPath: path)
  case o
  of foTreatAutomatic: result.treatKind = "automatic"
  of foShot: result.treatKind = kindName(rkShotGather)
  of foContinuous: result.treatKind = kindName(rkReceiverContinuous)
  of foSliced: result.treatKind = kindName(rkReceiverSliced)
  of foOrderAutomatic:
    result.treatGrouping = "automatic"
    result.treatSubSort = "automatic"
  of foNoGrouping: result.treatGrouping = groupingName(tgNone)
  of foFlag: result.treatGrouping = groupingName(tgByFlag)
  of foComponent: result.treatGrouping = groupingName(tgByComponent)
  of foStation: result.treatSubSort = subSortName(tsByStation)
  of foTime: result.treatSubSort = subSortName(tsByTime)
  else: discard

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
      "out of the table, the arrow keys and Follow the latest; an explicit open " &
      "always works."
  of foFolder:
    let title = st.fileList.title
    (if title.len > 0: title & "\n" else: "") & "The folders opened before are in this list."
  of foOpenFolder: OpenFolderWords & "\nShortcut: " & OpenFolderShortcut
  of foRefresh, foRetry: RefreshTip
  of foDataFolder: st.filesStar.explain
  of foChooseSystem:
    "Choose the one geographic system (the datum) these files give " &
      "their latitude and longitude in: they load on the map with it. Files of an import " &
      "with a seismic file open load on the map only: import the survey again to match " &
      "them to its traces."
  of foUp: st.upState.words
  of foController:
    "Show only this controller's sweeps. A .vib takes its controller from the .dat of its " &
      "sweep, never from the folder it is in. A .vib with no .dat has no controller."
  of foVibrator:
    "Show only this vibrator's sweeps (the vibrator ID in the .dat's QC record; a .vib " &
      "takes it from the .dat of its sweep)"

  of foSort:
    SortTip & "a column. The order is saved in layout.nif. When the saved column is " &
      "missing, the table sorts by name. Right-click a header to show or hide columns."
  of foEnterFolder: "A folder: double-click it, or press Enter on it, to list it."
  of foFile: "Select a file to show it. A survey file opens in Import survey, or is read again " &
    "if it is on the map."
  of foTreat: "Choose the kind of recording for this file."
  of foOrder: "Choose how this file's traces are grouped and sorted."
  of foTreatAutomatic: "Use the kind of recording told from the file."
  of foShot, foContinuous, foSliced: "Treat the file as a " & filesLabel(o) & "."
  of foOrderAutomatic: "Use the grouping and sort order told from the file."
  of foNoGrouping: "Show traces without grouping."
  of foFlag: "Group traces by flag."
  of foComponent: "Group traces by component."
  of foStation: "Sort traces by station."
  of foTime: "Sort traces by time."
  of foCancel: "Stop listing the folder: what was found stays listed"
  of foWaitCancel: "Stop listing the folder"

func filesTreatSelected*(o: FilesOption; t: TreatAs): bool =
  ## Whether a choice is ticked in a Files row's menu.
  case o
  of foTreatAutomatic: t.kind.isNone
  of foShot: t.kind == some(rkShotGather)
  of foContinuous: t.kind == some(rkReceiverContinuous)
  of foSliced: t.kind == some(rkReceiverSliced)
  of foOrderAutomatic: not t.orderSet
  of foNoGrouping: t.grouping == some(tgNone)
  of foFlag: t.grouping == some(tgByFlag)
  of foComponent: t.grouping == some(tgByComponent)
  of foStation: t.subSort == some(tsByStation)
  of foTime: t.subSort == some(tsByTime)
  else: false

func hasSignatureEntries(list: FileList): bool =
  # Index through the borrowed listing so the scan never copies entries.
  for i in 0..<list.entries.len:
    if list.entries[i].kind in SignatureFileKinds: return true

func treatChange(o: FilesOption; command: Command): string =
  result = "command \"" & $ckTreatAs & "\": treatPath (a seismic file listed or open)"
  if o in {foTreat, foOrder}:
    result.add(if o == foTreat: ", treatKind." else: ", treatGrouping or treatSubSort.")
  else:
    for (field, value) in [("treatKind", command.treatKind),
        ("treatGrouping", command.treatGrouping), ("treatSubSort", command.treatSubSort)]:
      if value.len > 0: result.add ", " & field & " (\"" & value & "\")"
    result.add '.'
  result.add " Requires change. At keep the choice is remembered with the file."

func filesSweepFilter*(st: AppState): SweepFilter =
  ## The signature-file filter used by the Files table and its option read.
  let book = st.windows.files
  SweepFilter(hide: not st.settings.files.listSignatureFiles,
    controller: book.controller.get(-1'i64), vibrator: book.vibrator.get(-1))

proc filesDocs*(st: AppState; overview = false): seq[OptionDoc] =
  ## Options in window order. The row menu reports the chosen seismic file's choices.
  ## An overview gives the controls through the sort header. A named read includes the
  ## row controls, row menus and footer. File row availability follows the table's filters.
  let book = st.windows.files
  template list: untyped = st.fileList
  let listed = st.settings.files.listSignatureFiles
  let hasSignatures = list.hasSignatureEntries
  let sweeps = listed and hasSignatures
  let sweepWhy = if listed: NoSignatureFiles else: "Signature files is off"
  let i = list.find(list.chosen)
  var treat = TreatAs()
  var menuWhy = "Right-click a seismic file to use its row menu"
  if i >= 0 and list.entries[i].kind.isSeismic:
    treat = list.entries[i].treat
    menuWhy = st.editsWaitTip(list.chosen)
  let wait = st.listingWait()
  let last = if overview: foSort else: high(FilesOption)
  for o in low(FilesOption)..last:
    var d = if o == foDataFolder: st.filesStar
      else: OptionDoc(id: "files." & $o, label: filesLabel(o), explain: filesTip(o, st))
    case o
    of foFilter:
      (d.value, d.change) = (book.filter, FilterChange)
    of foFollow:
      (d.value, d.change) = (onOff(st.settings.files.followLatest), FollowChange)
    of foSubfolders:
      (d.value, d.change) = (onOff(st.includesSubfolders), SubfoldersChange)
    of foSignatures:
      d.value = onOff(listed)
      if not signatureFilesShown(listed, hasSignatures): d.whyNot = NoSignatureFiles
      d.refused = "no command sets it: it is the window's tick (the same as in Settings)"
    of foFolder:
      (d.value, d.change) = (list.folder, BrowseChange)
    of foDataFolder: discard
    of foOpenFolder:
      d.refused = "it opens the system's folder dialog; an agent lists a folder with browse"
    of foRefresh:
      d.change = BrowseChange
      if list.folder.len == 0 and list.asked.len == 0: d.whyNot = "Nothing has been listed"
    of foUp:
      d.change = BrowseChange
      let (ok, words) = st.upState
      if not ok: d.whyNot = words
    of foChooseSystem:
      let count = st.waitingForCrs.len
      d.value = $count & " waiting"
      if count == 0: d.whyNot = "No survey file waits for a coordinate system"
      d.refused = "the chooser acts on every waiting file. Use choose crs and load survey " &
        "for individual files"
    of foController:
      d.value = if book.controller.isSome and book.controller.get >= 0:
        $book.controller.get else: "all"
      d.change = SweepChange
      if not sweeps and d.value == "all": d.whyNot = sweepWhy
    of foVibrator:
      d.value = if book.vibrator.isSome and book.vibrator.get >= 0:
        $book.vibrator.get else: "all"
      d.change = SweepChange
      if not sweeps and d.value == "all": d.whyNot = sweepWhy
    of foSort:
      d.value = "default"
      if book.order.isSome:
        let order = book.order.get
        d.value = $order.column & (if order.descending: " descending" else: " ascending")
      d.change = "command \"" & $ckWindows & "\": window \"files\", windowPatch.order " &
        "(column, descending). Requires keep."
    of foEnterFolder:
      d.value = $list.subfolders.len
      d.change = BrowseChange
      if list.folder.len == 0 or list.subfolders.len == 0: d.whyNot = "No subfolder rows"
    of foFile:
      d.value = list.chosen
      if not list.hasFileRows(book.filter, st.filesSweepFilter): d.whyNot = "No file rows"
      d.change = "command \"" & $ckShowFile & "\": path, panel. For survey files use load survey."
    of foTreat..foTime:
      d.whyNot = menuWhy
      d.change = treatChange(o, filesTreatCommand(o, ""))
      case o
      of foTreat:
        d.value = if treat.kind.isSome: kindName(treat.kind.get) else: "automatic"
      of foOrder:
        let grouping = if treat.grouping.isSome: groupingName(treat.grouping.get) else: "automatic"
        let sort = if treat.subSort.isSome: subSortName(treat.subSort.get) else: "automatic"
        d.value = "grouping: " & grouping & ", sort: " & sort
      else: d.value = onOff(filesTreatSelected(o, treat))
    of foCancel, foWaitCancel:
      let job = if o == foCancel: list.job else: wait.job
      if job == NoJob or (o == foCancel and not list.scanning):
        d.whyNot = "No listing job to cancel"
      else: d.value = $int(job)
      d.change = "command \"" & $ckCancelJob & "\": job (the listing job ID)."
    of foRetry:
      d.change = "command \"" & $ckRetry & "\": retry the listing."
      if wait.kind == wkNone: d.whyNot = "The folder is answering"
      else: d.value = wait.path
    d.available = d.whyNot.len == 0
    result.add d
