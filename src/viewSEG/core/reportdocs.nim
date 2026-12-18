## Labels, tooltips and current option descriptions for Trace quality and Missing traces.
## The Trace quality read describes the saved settings and the report work the application
## holds. Choices kept by the window have no reported value.
##
## The two windows share their controls' rows (`ReportOption`) but for the one that picks
## the stations' side, and word them for what each does. Run is offered to an agent as a
## command of its own (`RunCommand`), refused for the reason the window's button is greyed
## (`runWhy`). The Missing traces rows are the same as before this module held Trace
## quality's other controls.

import std/options
import optiondocs, qualityreport, state
import records/jobcountread
from reads/files import recordsOn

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

  QualityOption* = enum
    ## Controls specific to Trace quality, in addition to ReportOption.
    qoFileAdd = "file.add"               ## Add job counts on the File tab.
    qoFolderAdd = "folder.add"           ## Add job counts on the Folder tab.
    qoAddConfirm = "add.confirm"         ## Yes in the Add job counts question.
    qoAddCancel = "add.cancel"           ## Cancel in the Add job counts question.
    qoFileStop = "file.stop"             ## Stop on the File tab while its scan runs.
    qoFolderStop = "folder.stop"         ## Stop on the Folder tab while its scan runs.
    qoUnread = "unread"                  ## The unread-files choice.
    qoDatabase = "tab.database"          ## The Database tab.
    qoDbSide = "database.side"           ## The Database side (receivers or shots).
    qoDbComponent = "database.component" ## The Database component choice.
    qoDbSort = "database.sort"           ## The Database order.
    qoDbExport = "database.export"       ## Export CSV... on the Database tab.
    qoDbPrevious = "database.previous"   ## Previous page on the Database tab.
    qoDbNext = "database.next"           ## Next page on the Database tab.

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

const
  QualityAddLabel* = "Add job counts"                         ## Label shared by both scan tabs.
  QualityStopLabel* = "Stop"                                  ## Label shared by both scan tabs.
  QualityReceivers* = "Receivers"                             ## Database receiver-side choice.
  QualityShots* = "Shots"                                     ## Database source-side choice.
  QualityComponents* = ["All", "Hydrophone", "Vertical", "Inline", "Crossline"]
    ## Database component choices in button order.
  QualityDbSorts*: array[CountSort, string] = ["Station", "Most missing", "Most faults",
    "Most unusable"]
    ## Database order labels, indexed by sort.
  QualityNoTraces* = "No traces were measured for this side." ## Why scan export is dimmed.
  QualityFirstPage = "The first page is shown."               ## Why Previous is dimmed.
  QualityLastPage = "There is no next page."                  ## Why Next is dimmed.
  QualityNoDatabase* = "Nothing is remembered in this run, so there are no job counts."
    ## Why the Database tab has no data source.
  QualityNoJobCounts* = "No job counts yet."
    ## The records database has no job counts.
  QualityNoPage = "No Database page is ready."
  UserChoice = "This is the user's choice in the window."
  UserAction = "The user does this in the window."
  NoScan = "No scan is running for this tab."

func qualityLabel*(o: QualityOption): string =
  ## The Trace quality control's visible label.
  case o
  of qoFileAdd, qoFolderAdd: QualityAddLabel
  of qoAddConfirm: "Yes"
  of qoAddCancel: "Cancel"
  of qoFileStop, qoFolderStop: QualityStopLabel
  of qoUnread: "Unread"
  of qoDatabase: "Database"
  of qoDbSide: QualityReceivers & " / " & QualityShots
  of qoDbComponent: "Component:"
  of qoDbSort: "Order:"
  of qoDbExport: rwQuality.optionLabel(roExport)
  of qoDbPrevious: "Previous"
  of qoDbNext: "Next"

func qualityTip*(o: QualityOption): string =
  ## The tooltip's words when the Trace quality control is usable.
  case o
  of qoFileAdd, qoFolderAdd: "Ask to add the job counts of this selection to the project."
  of qoAddConfirm: "Add the job counts of this selection with the switches shown above."
  of qoAddCancel: "Close the question without adding job counts."
  of qoFileStop, qoFolderStop: "Stop measuring the traces for this tab."
  of qoUnread: "List the files the scan could not read and why."
  of qoDatabase: "The whole job, from the counts stored in the project's database. It does " &
    "not depend on the file shown or on a folder."
  of qoDbSide: "List the stored counts by receiver station or by shot."
  of qoDbComponent: "Show the counts for all traces or for one component group."
  of qoDbSort: "Order the list by station, most faults or most unusable traces."
  of qoDbExport: "Writes every row of this list, not only the page shown, to a CSV file."
  of qoDbPrevious: "Show the previous page of stored counts."
  of qoDbNext: "Show the next page of stored counts."

const
  QualityColLine* = "Line"
    ## Header of a station table column.
  QualityColPoint* = "Point"
    ## Header of a station table column.
  QualityColLacking* = "Lacks component"
    ## Header of a station table column.
  QualityColLackFiles* = "Files lacking"
    ## Header of a station table column.
  QualityColSeen* = "Traces"
    ## Header of a station table column.
  QualityColKilled* = "Killed"
    ## Header of a station table column.
  QualityColBad* = "Bad"
    ## Header of a station table column.
  QualityColHeaderDead* = "Dead"
    ## Header of a station table column.
  QualityColAllZero* = "All zero"
    ## Header of a station table column.
  QualityColConstant* = "Constant"
    ## Header of a station table column.
  QualityColClipped* = "Clipped"
    ## Header of a station table column.
  QualityColSpiky* = "Spiky"
    ## Header of a station table column.
  QualityColDcOffset* = "DC offset"
    ## Header of a station table column.
  QualityColNonFinite* = "Not finite"
    ## Header of a station table column.
  QualityColNoisyTested* = "Tested (noisy)"
    ## Header of a station table column.
  QualityColNoisy* = "Noisy"
    ## Header of a station table column.
  QualityColWeakTested* = "Tested (weak)"
    ## Header of a station table column.
  QualityColWeak* = "Weak"
    ## Header of a station table column.
  QualityLineTip* = "The line of the station: the receiver of a shot gather's traces, the source " &
    "of a receiver gather's."
    ## Tooltip of a station table column header.
  QualityPointTip* = "The point of the station."
    ## Tooltip of a station table column header.
  QualityLackingTip* = "The components a file has at other stations that this station has no " &
    "trace of there, while it has a trace of another component; those of any file. Empty " &
    "when it lacked none."
    ## Tooltip of a station table column header.
  QualityLackFilesTip* = "In how many files the station lacked a component: the file has it at " &
    "other stations, this station has none of it there."
    ## Tooltip of a station table column header.
  QualitySeenTip* = "Traces read, killed ones included, of all the components of the station."
    ## Tooltip of a station table column header.
  QualityDeadTip* = "Traces the header marks dead. A dead trace is not also counted as all zero."
    ## Tooltip of a station table column header.
  QualityZeroTip* = "Traces whose every finite sample is zero."
    ## Tooltip of a station table column header.
  QualityConstantTip* = "Traces whose samples are all the same value."
    ## Tooltip of a station table column header.
  QualityClippedTip* = "Traces with runs of samples stuck at their maximum."
    ## Tooltip of a station table column header.
  QualitySpikyTip* = "Traces with samples far above their neighbours."
    ## Tooltip of a station table column header.
  QualityDcTip* = "Traces whose mean is large against their spread, so they sit away from zero."
    ## Tooltip of a station table column header.
  QualityNonFiniteTip* = "Traces with a sample that is not a finite number."
    ## Tooltip of a station table column header.
  ScanJudgesTip = "The scan judges the samples as recorded, with your kills and noise " &
    "settings, but without the per-trace filters, reversals, shifts or template-only " &
    "restriction the map applies to the record shown."
  QualityNoisyTestedTip* = "Traces the noisy test judged: those outside the area around the " &
    "source, in a record that could be judged. Killed, dead and auxiliary traces are not."
    ## Tooltip of a station table column header.
  QualityNoisyTip* = "Of the traces tested for noisy, those much louder than the others of their " &
    "record. Not counted as bad. Empty when no trace was tested for noisy. " & ScanJudgesTip
    ## Tooltip of a station table column header.
  QualityWeakTestedTip* = "Traces the weak test judged: as for noisy, and those inside the area " &
    "around the source too."
    ## Tooltip of a station table column header.
  QualityWeakTip* = "Of the traces tested for weak, those much quieter than the others of their " &
    "record. Not counted as bad. Empty when no trace was tested for weak. " & ScanJudgesTip
    ## Tooltip of a station table column header.
  QualityKilledTip* = "Traces an edit killed. They are counted as killed, not as bad, and " &
    "are not measured."
    ## Tooltip of a station table column header.
  QualityBadTip* = "Traces with a finding. A killed trace is not among them."
    ## Tooltip of a station table column header.

func headerTip*(name: string): string =
  ## The tooltip of column title `name`, or "" when the title says enough.
  case name
  of QualityColLine: QualityLineTip
  of QualityColPoint: QualityPointTip
  of QualityColLacking: QualityLackingTip
  of QualityColLackFiles: QualityLackFilesTip
  of QualityColSeen: QualitySeenTip
  of QualityColClipped: QualityClippedTip
  of QualityColSpiky: QualitySpikyTip
  of QualityColKilled: QualityKilledTip
  of QualityColBad: QualityBadTip
  of QualityColHeaderDead: QualityDeadTip
  of QualityColAllZero: QualityZeroTip
  of QualityColConstant: QualityConstantTip
  of QualityColDcOffset: QualityDcTip
  of QualityColNonFinite: QualityNonFiniteTip
  of QualityColNoisyTested: QualityNoisyTestedTip
  of QualityColNoisy: QualityNoisyTip
  of QualityColWeakTested: QualityWeakTestedTip
  of QualityColWeak: QualityWeakTip
  else: ""

const
  QualityColumnNames*: array[StationSortColumn, string] = [QualityColLine, QualityColPoint,
    QualityColLacking,
    QualityColLackFiles, QualityColSeen, QualityColKilled, QualityColBad, QualityColHeaderDead,
    QualityColAllZero, QualityColConstant, QualityColClipped,
    QualityColSpiky, QualityColDcOffset, QualityColNonFinite, QualityColNoisyTested,
    QualityColNoisy, QualityColWeakTested, QualityColWeak]
    ## Sortable station headings in draw order.
  ColumnIds: array[StationSortColumn, string] = ["line", "point", "lacking", "lackfiles",
    "traces", "killed", "bad", "dead", "zero", "constant", "clipped", "spiky", "offset",
    "nonfinite", "noisytested", "noisy", "weaktested", "weak"]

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

func reportDoc(w: ReportWindow; o: ReportOption; st: AppState): OptionDoc =
  let why = w.whyNot(o, st)
  result = OptionDoc(id: $w & "." & $o, label: w.optionLabel(o),
    explain: w.optionTip(o), value: w.valueOf(o, st), available: why.len == 0, whyNot: why)
  case o
  of roFolder, roSubfolders, roUntold:
    result.change = ReportChange
  of roRun:
    result.change = RunCommand[w]
  else:
    result.refused = NoCommand

func qualityAddWhy*(st: AppState; consumer: JobCountConsumer): string =
  ## The reason the selection's Add job counts button is greyed, or "" when it can ask.
  addJobCountsWhy(st.inProject, st.jobCounts.writing,
    st.jobCounts.previewStatus(consumer) == psReady)

func qualityPageWhy*(o: QualityOption; view: CountView): string =
  ## Why the named page button is greyed on an answered Database tab, or "".
  case o
  of qoDbPrevious: (if view.pageNumber == 0: QualityFirstPage else: "")
  of qoDbNext: (if view.page.next.isNone: QualityLastPage else: "")
  else: ""

func qualityDoc(o: QualityOption; st: AppState): OptionDoc =
  result = OptionDoc(id: "quality." & $o, label: o.qualityLabel, explain: o.qualityTip)
  case o
  of qoFileAdd, qoFolderAdd:
    let consumer = if o == qoFileAdd: jcQuality else: jcQualityFolder
    result.whyNot = st.qualityAddWhy(consumer)
    result.change = "command \"" & $ckAddJobCounts & "\": jobConsumer " &
      $(ord(consumer) + 1) & ". Requires keep and confirmation."
  of qoFileStop, qoFolderStop:
    let run = st.folderRun(frQuality)
    let job = if o == qoFileStop: st.jobCounts.previewJob(jcQuality)
      elif run.stage == rsRunning: run.job
      else: NoJob
    if job == NoJob: result.whyNot = NoScan
    else: result.value = $int(job)
    result.change = "command \"" & $ckCancelJob & "\": job from this row's value. Requires change."
  of qoDbExport, qoDbPrevious, qoDbNext:
    let view = st.jobCounts.tabs[ctQuality]
    result.whyNot = if not st.recordsOn: QualityNoDatabase
      elif view.why.len > 0: view.why
      elif not view.have: QualityNoPage
      elif view.page.state == cpEmpty: QualityNoJobCounts
      else: o.qualityPageWhy(view)
    result.refused = UserAction
  of qoDbSide, qoDbComponent, qoDbSort:
    result.whyNot = UserChoice
    result.refused = UserChoice
  else:
    result.refused = UserAction
  result.available = result.whyNot.len == 0

func qualityReportDoc(o: ReportOption; st: AppState): OptionDoc =
  result = rwQuality.reportDoc(o, st)
  case o
  of roFolder, roSubfolders, roUntold:
    let field = if o == roSubfolders: "subfolders" else: $o
    result.change = "command \"" & $ckReportOptions &
      "\": reportWindow quality, reportOptions." & field & ". Requires keep."
  of roTabFile, roTabFolder:
    result.refused = UserChoice
  of roSide, roStats, roFilter:
    result.refused = UserChoice
    result.whyNot = UserChoice
    result.available = false
  of roExport:
    result.refused = UserAction
    result.whyNot = "The user chooses the table to export in the window."
    result.available = false
  of roRun: discard

func qualityDocs*(st: AppState; overview = false): seq[OptionDoc] =
  ## Trace quality controls in draw order. The overview gives the original report rows.
  if overview:
    for o in ReportOption:
      result.add o.qualityReportDoc(st)
    return
  result.add roTabFile.qualityReportDoc(st)
  for o in [qoFileAdd, qoAddConfirm, qoAddCancel, qoFileStop]:
    result.add o.qualityDoc(st)
  for o in [roTabFolder, roFolder, roSubfolders, roRun, roUntold]:
    result.add o.qualityReportDoc(st)
  for o in [qoFolderAdd, qoFolderStop]:
    result.add o.qualityDoc(st)
  for o in [roSide, roExport, roStats]:
    result.add o.qualityReportDoc(st)
  result.add qoUnread.qualityDoc(st)
  result.add roFilter.qualityReportDoc(st)
  for c, name in QualityColumnNames:
    result.add OptionDoc(id: "quality.sort." & ColumnIds[c], label: name, explain: headerTip(name),
      whyNot: UserChoice, refused: UserChoice)
  for o in qoDatabase..qoDbNext:
    result.add o.qualityDoc(st)

func missingDocs*(st: AppState): seq[OptionDoc] =
  ## The Missing traces window's options in the order the window shows them, with their
  ## state now.
  for o in ReportOption:
    if o != roSide:
      result.add rwMissing.reportDoc(o, st)
