## Labels, tooltips and current option descriptions for Trace quality and Missing traces.
## The named reads describe the saved settings and the report work the application
## holds. Choices kept by either window have no reported value.

import std/options
from missingpdf import MissingPdfPaper
import optiondocs, qualityreport, state
import records/jobcountread
from reads/files import recordsOn

export ReportWindow

type
  ReportOption* = enum ## Overview controls: File and Folder tabs, folder, subfolders, Run,
                       ## untold, station side (Trace quality), CSV export, statistics and filter.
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

  MissingOption* = enum                     ## Controls specific to Missing traces.
    moFileAdd = "file.add"                  ## Add the File preview's counts.
    moFolderAdd = "folder.add"              ## Add the Folder preview's counts.
    moAddConfirm = "add.confirm"            ## Yes in the Add job counts question.
    moAddCancel = "add.cancel"              ## Cancel in the Add job counts question.
    moFileStop = "file.stop"                ## Stop the File scan.
    moFolderStop = "folder.stop"            ## Stop the Folder scan.
    moFigures = "figures"                   ## Hover help of each statistic line, not a control.
    moExportPdf = "export.pdf"              ## Export the File or Folder table to PDF.
    moPdfPaper = "pdf.paper"                ## Choose the paper size of the PDF.
    moSkipped = "skipped"                   ## Show skipped files.
    moUnmatched = "unmatched"               ## Show unmatched records.
    moNotChecked = "notchecked"             ## Show files left out of the Folder scan.
    moReceiverLine = "sort.receiver.line"   ## Sort by receiver line.
    moReceiverPoint = "sort.receiver.point" ## Sort by receiver point.
    moSourceLine = "sort.source.line"       ## Sort by source line.
    moSourcePoint = "sort.source.point"     ## Sort by source point.
    moMissing = "sort.missing"              ## Sort by missing records.
    moDatabase = "tab.database"             ## Switch to the Database tab.
    moDbSide = "database.side"              ## Choose receivers or shots.
    moDbAllRows = "database.allrows"        ## Include rows with nothing missing.
    moDbSort = "database.sort"              ## Choose stored count order.
    moDbExport = "database.export"          ## Export stored counts as CSV.
    moDbPrevious = "database.previous"      ## Show the previous page.
    moDbNext = "database.next"              ## Show the next page.

const
  SettingBacked* = {roFolder, roSubfolders, roUntold}
    ## The saved options common to `QualityView` and `MissingView`.
  MissingSettingBacked = {moPdfPaper}
  PdfPaperLabels*: array[MissingPdfPaper, string] = ["Letter", "A4"] ## Paper sizes as shown.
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
  RunCommand = "command \"" & $ckRunQuality & "\": runs the folder with the options above, " &
    "the same job as Run; the job is in the answer. To read the result, request `quality` " &
    "and read `quality.run`. Requires change."
    ## the Trace quality Run's command; Missing traces words its own in missingReportDoc

static:
  # A field of either view without an option here: the table must say what it does.
  var fields = 0
  for _, _ in QualityView().fieldPairs: inc fields
  doAssert fields == SettingBacked.card, "a setting of the Trace quality window has no option"
  fields = 0
  for _, _ in MissingView().fieldPairs: inc fields
  doAssert fields == SettingBacked.card + MissingSettingBacked.card,
    "a setting of the Missing traces window has no option"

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
    "Writes the rows matching the text filter, in table order, to a CSV file you choose. A" &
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

func missingLabel*(o: MissingOption): string =
  ## The control's visible label, before any count is appended.
  case o
  of moFileAdd, moFolderAdd: QualityAddLabel
  of moAddConfirm: qoAddConfirm.qualityLabel
  of moAddCancel: qoAddCancel.qualityLabel
  of moFileStop, moFolderStop: QualityStopLabel
  of moFigures: "Help for the statistic lines"
  of moExportPdf: "Export PDF..."
  of moPdfPaper: "PDF paper"
  of moSkipped: "Skipped"
  of moUnmatched: "Unmatched"
  of moNotChecked: "Not checked"
  of moReceiverLine: "Receiver line"
  of moReceiverPoint: "Receiver point"
  of moSourceLine: "Source line"
  of moSourcePoint: "Source point"
  of moMissing: "Missing"
  of moDatabase: qoDatabase.qualityLabel
  of moDbSide: qoDbSide.qualityLabel
  of moDbAllRows: "All rows"
  of moDbSort: qoDbSort.qualityLabel
  of moDbExport: rwMissing.optionLabel(roExport)
  of moDbPrevious: qoDbPrevious.qualityLabel
  of moDbNext: qoDbNext.qualityLabel

func missingTip*(o: MissingOption): string =
  ## The tooltip when the control is usable.
  case o
  of moFileAdd, moFolderAdd: qoFileAdd.qualityTip
  of moAddConfirm: qoAddConfirm.qualityTip
  of moAddCancel: qoAddCancel.qualityTip
  of moFileStop, moFolderStop: "Stop checking the traces for this tab."
  of moFigures:
    "In the template, found and missing: each station (line and point) counts " &
      "once, over all the records. In the line counted per record, a station counts once for " &
      "each record that calls for it, so found and missing can add up to more than the " &
      "template: a station found in one record and missing from another is in both."
  of moSkipped: "List the files the scan skipped and why."
  of moExportPdf: "Write the table and its figures as a printable PDF."
  of moPdfPaper: "Choose Letter or A4 for the PDF. The choice is kept with your settings."
  of moUnmatched: "List the records the scan could not match and why."
  of moNotChecked: "List the files the scan left out of the check and why."
  of moReceiverLine, moReceiverPoint, moSourceLine, moSourcePoint:
    "Sort by " & o.missingLabel & ". Shift-click adds a sort column."
  of moMissing:
    "The records (of the files) whose relation record calls for this station and " &
      "that do not have it."
  of moDatabase: qoDatabase.qualityTip
  of moDbSide: qoDbSide.qualityTip
  of moDbAllRows:
    "Off: only the rows with something missing. The figures above are always of all rows."
  of moDbSort: "Order the list by station or most missing traces."
  of moDbExport: qoDbExport.qualityTip
  of moDbPrevious: qoDbPrevious.qualityTip
  of moDbNext: qoDbNext.qualityTip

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
  QualityColSnrTested* = "Tested (SNR)" ## Traces tested against the project minimum.
  QualityColLowSnr* = "Low SNR"         ## Traces below that minimum.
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
  QualitySnrTestedTip* = "Traces with a measured signal-to-noise ratio tested against " &
    "Minimum SNR (dB) in Project > Project settings... > QC limits. " &
    "Each trace of a node counts. The noise " &
    "exclusion area does not apply. Empty when no trace was tested."
    ## Tooltip for the number of traces tested for low SNR.
  QualityLowSnrTip* = "Tested traces below the minimum SNR used for this scan. " &
    "These do not count as bad. Empty when no trace was tested."
    ## Tooltip for the number of traces below the minimum.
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
  of QualityColSnrTested: QualitySnrTestedTip
  of QualityColLowSnr: QualityLowSnrTip
  else: ""

const
  QualityColumnNames*: array[StationSortColumn, string] = [QualityColLine, QualityColPoint,
    QualityColLacking,
    QualityColLackFiles, QualityColSeen, QualityColKilled, QualityColBad, QualityColHeaderDead,
    QualityColAllZero, QualityColConstant, QualityColClipped,
    QualityColSpiky, QualityColDcOffset, QualityColNonFinite, QualityColNoisyTested,
    QualityColNoisy, QualityColWeakTested, QualityColWeak, QualityColSnrTested, QualityColLowSnr]
    ## Sortable station headings in draw order.
  ColumnIds: array[StationSortColumn, string] = ["line", "point", "lacking", "lackfiles",
    "traces", "killed", "bad", "dead", "zero", "constant", "clipped", "spiky", "offset",
    "nonfinite", "noisytested", "noisy", "weaktested", "weak", "snrtested", "lowsnr"]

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
    if w == rwQuality:
      result.change = RunCommand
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
  ## Trace quality controls in draw order. The overview keeps the original IDs with
  ## current availability and command text.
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

func missingReportDoc(o: ReportOption; st: AppState): OptionDoc =
  result = rwMissing.reportDoc(o, st)
  case o
  of roFolder, roSubfolders, roUntold:
    result.change = "command \"" & $ckReportOptions &
      "\": reportWindow missing, reportOptions." & $o & ". Requires keep."
  of roRun:
    result.change = "command \"" & $ckRunMissing &
      "\": uses the saved Missing traces folder options. The answer gives the job number." &
      " Request `missing` and read `missing.run`. Requires change."
  of roTabFile, roTabFolder:
    result.refused = UserChoice
  of roStats, roFilter:
    result.refused = UserChoice
    if result.available:
      result.whyNot = UserChoice
      result.available = false
  of roExport:
    result.refused = UserAction
    if result.available:
      result.whyNot = "The user chooses the table to export in the window."
      result.available = false
  of roSide:
    discard

func missingDbWhy*(o: MissingOption; view: CountView): string =
  ## Why Previous or Next is disabled on a displayed Missing traces Database page.
  case o
  of moDbPrevious: qoDbPrevious.qualityPageWhy(view)
  of moDbNext: qoDbNext.qualityPageWhy(view)
  else: ""

func missingDoc(o: MissingOption; st: AppState): OptionDoc =
  result = OptionDoc(id: "missing." & $o, label: o.missingLabel, explain: o.missingTip)
  case o
  of moFileAdd, moFolderAdd:
    let consumer = if o == moFileAdd: jcMissing else: jcMissingFolder
    result.whyNot = st.qualityAddWhy(consumer)
    result.change = "command \"" & $ckAddJobCounts & "\": jobConsumer " &
      $(ord(consumer) + 1) & ". Requires keep and confirmation."
  of moFileStop, moFolderStop:
    let run = st.folderRun(frMissing)
    let job = if o == moFileStop: st.jobCounts.previewJob(jcMissing)
      elif run.stage == rsRunning: run.job
      else: NoJob
    if job == NoJob: result.whyNot = NoScan
    else: result.value = $int(job)
    result.change = "command \"" & $ckCancelJob & "\": job from this row's value. Requires change."
  of moDbExport, moDbPrevious, moDbNext:
    let view = st.jobCounts.tabs[ctMissing]
    result.whyNot = if not st.recordsOn: QualityNoDatabase
      elif view.why.len > 0: view.why
      elif not view.have: QualityNoPage
      elif view.page.state == cpEmpty: QualityNoJobCounts
      else: o.missingDbWhy(view)
    result.refused = UserAction
  of moFigures:
    result.refused = "Informational. This row gives hover help for the statistic lines."
  of moExportPdf:
    result.whyNot = "The user chooses the table to export in the window."
    result.refused = UserAction
  of moPdfPaper:
    result.value = PdfPaperLabels[st.settings.missing.pdfPaper]
    result.refused = NoCommand
  of moDatabase, moDbSide, moDbAllRows, moDbSort, moReceiverLine..moMissing:
    result.whyNot = UserChoice
    result.refused = UserChoice
  else:
    result.refused = UserAction
  result.available = result.whyNot.len == 0

func missingDocs*(st: AppState; overview = false): seq[OptionDoc] =
  ## Missing traces controls in draw order, or the original nine report rows in the overview.
  if overview:
    for o in ReportOption:
      if o != roSide:
        result.add o.missingReportDoc(st)
    return
  result.add roTabFile.missingReportDoc(st)
  for o in [moFileAdd, moAddConfirm, moAddCancel, moFileStop]:
    result.add o.missingDoc(st)
  for o in [roTabFolder, roFolder, roSubfolders, roRun, roUntold]:
    result.add o.missingReportDoc(st)
  for o in [moFolderAdd, moFolderStop, moFigures]:
    result.add o.missingDoc(st)
  result.add roExport.missingReportDoc(st)
  for o in [moExportPdf, moPdfPaper]:
    result.add o.missingDoc(st)
  result.add roStats.missingReportDoc(st)
  for o in moSkipped..moNotChecked:
    result.add o.missingDoc(st)
  result.add roFilter.missingReportDoc(st)
  for o in moReceiverLine..moMissing:
    result.add o.missingDoc(st)
  for o in moDatabase..moDbNext:
    result.add o.missingDoc(st)
