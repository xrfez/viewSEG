## What each option of the Trace quality window and the Missing traces window says
## about itself: one table of labels and sentences that the windows' tooltips and the
## agent's `state` both read, so the two cannot differ. The two windows have the same
## controls but for the one that picks the stations' side, and word them for what each
## does: measure a file's traces, or check it for missing stations.
##
## A window draws its tooltip from `optionTip` and its label from `optionLabel`;
## `qualityDocs` and `missingDocs` give the same, with the value now and whether the
## option can be used now, to the agent. Run is offered to an agent as a command of its own
## (`RunCommand`), refused for the reason the window's button is greyed (`runWhy`).

import optiondocs, state

export ReportWindow

type
  ReportOption* = enum
    ## Every control of the two windows that the user can set or press.
    roTabFile = "tab.file"
    roTabFolder = "tab.folder"
    roFolder = "folder"
    roSubfolders = "subfolders"
    roRun = "run"
    roUntold = "untold"
    roSide = "side"
    roExport = "export"
    roStats = "statistics"
    roFilter = "filter"

const
  SettingBacked* = {roFolder, roSubfolders, roUntold}
    ## the options the program keeps in the settings (`QualityView`, `MissingView`): a
    ## field added to either needs an option here
  NeedFileWhy* = "Open a file first."
  QualitySignatureWhy* = "A vibrator signature file is not measured here: use Vibrator QC."
  MissingSignatureWhy* = "A vibrator signature file is not checked: it holds no survey" &
    " stations."
  NoRelationsWhy* = "No relation records (X records) are imported, so there is nothing to" &
    " check against: import a survey with an X or O relation file."
  NeedFolderWhy* = "Choose a folder first."
  ReceiversOption* = "Receiver stations (shot gathers, continuous recordings)"
  SourcesOption* = "Source stations (receiver gathers)"
  UntoldLabel* = "Files whose kind cannot be told are:"
  UntoldTip* = "A file of one receiver and one source may be one slice of a receiver or a " &
    "shot of one receiver. When every file whose kind is told is of one side, such files " &
    "are taken as that side; here you can say what they are taken as instead. A kind set " &
    "in the Files window always wins."
  UntoldNames*: array[UntoldKind, string] = ["not checked", "shot gathers", "receiver gathers"]
  ReportChange = "command \"" & $ckReportOptions & "\": reportWindow and reportOptions" &
    " (folder, subfolders or untold). Requires keep."
  NoCommand = "The window keeps this; no command is offered to an agent."
  RunGoingWhy* = "A run is going: wait for it to end, or stop it (\"cancel job\")."
    ## why Run does not start again while the window's folder run goes
  RunCommand: array[ReportWindow, string] = [
    "command \"" & $ckRunQuality & "\": runs the folder with the options above, the " &
      "same job as Run; the job is in the answer and the result in this part's `run`. " &
      "Requires change.",
    "command \"" & $ckRunMissing & "\": runs the folder with the options above, the " &
      "same job as Run; the job is in the answer and the result in this part's `run`. " &
      "Requires change."]

static:
  # A field of either view without an option here: the table must say what it does.
  var fields = 0
  for _, _ in QualityView().fieldPairs: inc fields
  doAssert fields == SettingBacked.card, "a setting of the Trace quality window has no option"
  fields = 0
  for _, _ in MissingView().fieldPairs: inc fields
  doAssert fields == SettingBacked.card, "a setting of the Missing traces window has no option"

func optionLabel*(w: ReportWindow; o: ReportOption): string =
  ## The option's label as the window shows it.
  case o
  of roTabFile: "File"
  of roTabFolder: "Folder"
  of roFolder: "Folder..."
  of roSubfolders: "Include subfolders"
  of roRun: "Run"
  of roUntold: UntoldLabel
  of roSide: ReceiversOption & " / " & SourcesOption
  of roExport: "Export CSV..."
  of roStats: "statistics in a second file"
  of roFilter:
    if w == rwQuality: "Filter by line, point or component" else: "Filter by line or point"

func optionTip*(w: ReportWindow; o: ReportOption): string =
  ## What the option does and what changes in the result: the window's tooltip.
  let (verb, doing) = if w == rwQuality: ("measure", "measures") else: ("check", "checks")
  case o
  of roTabFile:
    "The file shown in the Seismic window, " & (if w == rwQuality: "measured" else: "checked") &
      " as soon as it is shown, and again when you show another file or change its kills" &
      " (not for a vibrator signature file)." &
      (if w == rwMissing: " Needs relation records." else: "")
  of roTabFolder:
    "The files of a folder you choose. Nothing is read until you press Run." &
      (if w == rwMissing: " Needs relation records." else: "")
  of roFolder:
    "Choose the folder the Folder tab " & doing & ". The choice is kept with your settings."
  of roSubfolders:
    "Also " & verb & " the files of the folders inside the chosen folder. Changing it" &
      " drops the answer until you press Run again."
  of roRun:
    "Starts the " & (if w == rwQuality: "measuring" else: "checking") & " of the chosen" &
      " folder. Needs a folder" & (if w == rwMissing: " and relation records" else: "") & "."
  of roUntold: UntoldTip
  of roSide:
    "When the files hold both shot gathers and receiver gathers, the table lists one side" &
      " at a time: receiver stations, or source stations. Shown only then."
  of roExport:
    "Writes the table as it is shown now, with your filter, to a CSV file you choose. A" &
      " file the scan read, or one that is open in viewSEG, is never replaced."
  of roStats:
    "Also write a file beside the one you save, with -statistics before the extension."
  of roFilter:
    if w == rwQuality:
      "Show only the stations whose line, point or lacking components hold every word" &
        " typed here."
    else: "Show only the stations whose line or point holds every word typed here."

func relationsLayer*(st: AppState): int =
  ## The loaded layer the Missing traces report reads: the first with X records, else the
  ## first with O records alone (its receiver gathers are checked); -1 for none.
  result = st.relationLayer
  if result < 0: result = st.survey.listedLayer(rdReceiver)

func shownFileOf(st: AppState): int =
  ## The session of the file the Seismic window shows; -1 for none.
  let panel = st.findPanel(MainPanel)
  if panel >= 0: st.shownFile(panel) else: -1

func untoldOf(w: ReportWindow; st: AppState): UntoldKind =
  if w == rwQuality: st.settings.quality.untold else: st.settings.missing.untold

func folderOf(w: ReportWindow; st: AppState): string =
  if w == rwQuality: st.settings.quality.folder else: st.settings.missing.folder

func subfoldersOf(w: ReportWindow; st: AppState): bool =
  if w == rwQuality: st.settings.quality.subfolders else: st.settings.missing.subfolders

func whyNot(w: ReportWindow; o: ReportOption; st: AppState): string =
  ## Why the option cannot be used now; "" when it can.
  let shown = st.shownFileOf
  let noRelations = w == rwMissing and st.relationsLayer < 0
  case o
  of roTabFile:
    if noRelations: result = NoRelationsWhy
    elif shown < 0: result = NeedFileWhy
    elif st.sessions[shown].isSignature:
      result = if w == rwQuality: QualitySignatureWhy else: MissingSignatureWhy
  of roTabFolder, roExport, roFilter, roStats:
    if noRelations: result = NoRelationsWhy
  of roRun:
    if noRelations: result = NoRelationsWhy
    elif w.folderOf(st).len == 0: result = NeedFolderWhy
    elif st.folderRun(if w == rwQuality: frQuality else: frMissing).stage in
        {rsListing, rsRunning}:
      result = RunGoingWhy
  of roFolder, roSubfolders, roUntold, roSide:
    discard

func runWhy*(w: ReportWindow; st: AppState): string =
  ## Why the window's Run does not start its folder now, as the greyed button says and an
  ## agent's run command is refused; "" when it can.
  w.whyNot(roRun, st)

func valueOf(w: ReportWindow; o: ReportOption; st: AppState): string =
  ## The setting's value as text; "" for what the window itself keeps.
  case o
  of roFolder:
    let f = w.folderOf(st)
    if f.len > 0: f else: "none"
  of roSubfolders: (if w.subfoldersOf(st): "on" else: "off")
  of roUntold: UntoldNames[w.untoldOf(st)]
  else: ""

func reportDocs(w: ReportWindow; st: AppState): seq[OptionDoc] =
  for o in ReportOption:
    if not (w == rwMissing and o == roSide):
      let why = w.whyNot(o, st)
      result.add OptionDoc(id: $w & "." & $o, label: w.optionLabel(o),
        explain: w.optionTip(o), value: w.valueOf(o, st), available: why.len == 0,
        whyNot: why, change: (if o in SettingBacked: ReportChange
        elif o == roRun: RunCommand[w]
        else: ""),
        refused: (if o in SettingBacked or o == roRun: "" else: NoCommand))

func qualityDocs*(st: AppState): seq[OptionDoc] =
  ## The Trace quality window's options in the order the window shows them, with their
  ## state now.
  rwQuality.reportDocs(st)

func missingDocs*(st: AppState): seq[OptionDoc] =
  ## The Missing traces window's options in the order the window shows them, with their
  ## state now.
  rwMissing.reportDocs(st)
