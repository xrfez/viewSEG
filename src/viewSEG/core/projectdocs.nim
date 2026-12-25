## The Project window's labels, tooltips and current values: one table that the window
## draws its controls from and the agent's `projectOptions` read gives.
## The fixed controls are `ProjectOption` rows (`projectDocs`); a sensor, a data
## folder and an earlier output each have rows of their own (`sensorDocs`, `folderDocs`,
## `earlierDocs`); the New project window's controls are `NewProjectOption` rows
## (`newProjectDocs`). `projectRows` lists the current Project controls in draw order,
## followed by the New project rows, even with that window closed and all its values empty.
## The noise rows take their words from `noiseDocs` and from `settingsdocs`, the limits'
## ranges from `qclimits`.

import std/[algorithm, options, strutils]
import app/jobcountcommit
import records/jobcountswitches
import command, components, noisearea, optiondocs, project, qclimits, sensors, settings,
    settingsdocs, state,
  units
from app/lifecycle import CloseProjectHelp
from app/crsstate import CrsLockedWords
from flows/files import surveyWorkRefusal
from flows/project import projectCloseRefusal
from flows/survey import surveyUpdateRefusal

type
  ProjectOption* = enum ## The Project window's fixed controls, in draw order.
    poImportAgain = "project.survey.again"
    poUpdate = "project.update"
    poAddFolder = "project.adddata"
    poSurveyClear = "project.survey.clear"
    poCrsChange = "project.crs.change"
    poCrsClear = "project.crs.clear"
    poCrsGrids = "project.crs.grids"
    poAmpCounts = "project.amplitude.counts"
    poAmpVolts = "project.amplitude.volts"
    poAmpPhysical = "project.amplitude.physical"
    poUseAmplitude = "project.qc.useprogram.amplitude"
    poClipRun = "project.qc.clip-run"
    poClipTolerance = "project.qc.clip-tolerance"
    poSpikeFactor = "project.qc.spike-factor"
    poSpikeHalfWindow = "project.qc.spike-half-window"
    poDcRatio = "project.qc.dc-ratio"
    poOutlierZ = "project.qc.outlier-z"
    poUseNoise = "project.qc.useprogram.noise"
    poNoiseAuto = "project.qc.noise.choice.auto"
    poNoiseTime = "project.qc.noise.choice.time"
    poNoiseRadius = "project.qc.noise.choice.radius"
    poNoiseSteps = "project.qc.noise.choice.steps"
    poFallbackBox = "project.qc.noise.fallback"
    poTimeBox = "project.qc.noise.time"
    poRadiusBox = "project.qc.noise.radius"
    poStepsBox = "project.qc.noise.steps"
    poAllLines = "project.qc.noise.all-lines"
    poTemplateOnly = "project.qc.noise.template-only"
    poUseTolerance = "project.qc.useprogram.tolerance"
    poTolerance = "project.qc.tolerance"
    poMinSnr = "project.qc.min-snr"
    poClearSnr = "project.qc.min-snr.clear"
    poJobShot = "project.job.kind.shot"
    poJobReceiver = "project.job.kind.receiver"
    poReceiversFiles = "project.job.receivers.files"
    poReceiversAppend = "project.job.receivers.append"
    poReceiversOverwrite = "project.job.receivers.overwrite"
    poSourcesFiles = "project.job.sources.files"
    poSourcesAppend = "project.job.sources.append"
    poSourcesOverwrite = "project.job.sources.overwrite"
    poJobClear = "project.job.clear"
    poClose = "project.close"

  NewProjectOption* = enum ## The New project window's controls, in draw order.
    npName = "project.new.name"
    npPlace = "project.new.place"
    npRemove = "project.new.remove"
    npAddData = "project.new.adddata"
    npPresets = "project.new.presets"
    npMake = "project.new.make"
    npCancel = "project.new.cancel"

  SensorPart* = enum ## The controls of one sensor row.
    spValue, spUnit, spRemove, spNaturalHz, spDamping

  FolderPart* = enum ## The controls of one data folder row.
    fpRemove, fpLocate, fpList

  EarlierPart* = enum ## The controls of one earlier output's row.
    epApply, epForget

const
  ClearSurveyWords* = "Clear survey"        ## The label of every Clear survey button and menu item.
  ClearSurveyHelp* = "Remove the imported survey: the traces show their own file's " &
    "coordinates again, the map loses the survey's points, and a project keeps no survey. " &
    "The survey files on disk and the seismic files are not touched"
    ## The tooltip of every Clear survey button and menu item.
  ClearJobCountsWords* = "Clear job counts" ## The label of every Clear job counts button and item.
  ClearJobCountsHelp* = "Zero every stored job count, error and fold of this project. " &
    "The survey, the shot log and the preplots stay"
    ## The tooltip of every Clear job counts button and menu item.
  AmplitudeInHelp* = "What the status bar's raw amplitude shows: the sample as the file has " &
    "it (counts), volts at the recorder's input, or ground motion or pressure through the " &
    "sensors below. Choosing volts or physical units adds the raw amplitude to the status bar."
    ## The tooltip of each of the three Raw amplitude in choices.
  ChoosePlaceWords* = "Choose..."           ## The New project window's place button label.
  ProjectDocsRefusal = "Only the user can do this, in the Project window."
  KeepOnly = " Requires keep."
  QcCommand = "command \"" & $ckQcLimits & "\": "
  AmplitudeChange = QcCommand & "qcSetAmplitude true and qcAmplitude (all six amplitude " &
    "limits, as project.qcLimits.qcAmplitude has them)." & KeepOnly
  NoiseChange = QcCommand & "qcSetNoise true, qcNoise (as project.qcLimits.qcNoise has it) and " &
    "qcNoiseFields (the fields to keep as the project's)." & KeepOnly
  SensorCommand = "command \"" & $ckSensor & "\": sensorComponent, "
  SensorChange = SensorCommand & "sensorValue, sensorUnit; sensorClearValue true takes the " &
    "sensitivity away." & KeepOnly
  FolderChange = "command \"" & $ckProjectFolder & "\": folderAction "
  WriteOnly = " Requires write."
  NewProjectChange = "command \"" & $ckNewProject & "\": projectPath (required, the folder " &
    "to create), projectName (optional, defaults to the folder name), dataFolders " &
    "(optional, defaults to the folder listed in Files) and takePresets (optional, defaults " &
    "to false)." & WriteOnly & " The values in the window are the user's draft. " &
    "Send your own values. The program starts again in the new project when a project is " &
    "already open, and the connection ends. Read state again after reconnecting. " &
    "With no project open, the new project opens in place."
  GatherLead = "Counts are read from the files of each add. "

func onOff(on: bool): string {.inline.} =
  if on: "on" else: "off"

func presentComponents*(st: AppState): seq[uint8] =
  ## The components of the files shown (the main plot's buttons) and of the sensors typed, in
  ## order, each once; then 0, the traces that name no component.
  let k = st.findPanel(MainPanel)
  if k >= 0:
    for c in st.panels[k].componentCodes:
      if c > 0 and c notin result: result.add c
  for r in st.sensors:
    if r.component != 0 and r.component notin result: result.add r.component
  result.sort
  result.add 0'u8 # the traces that name no component have a row to type in, always

func limitOption(label, explain, value, change: string; unit = ""): OptionDoc =
  OptionDoc(label: label, explain: explain, value: value, unit: unit, change: change)

func jobDocs(st: AppState; result: var array[ProjectOption, OptionDoc]) =
  ## The Job counts section's rows: what is read of the job, and the switches of the adds to come.
  let view = st.jobCounts.job
  let why = clearRefusal(st.jobCounts.writing, true)
  let kind = if view.have: view.page.kind else: ""
  let unset = kind notin ["shot", "receiver"]
  let choice = st.jobCounts.switchChoice
  var shown = choice
  if not unset:
    let now = chosenSwitches(if kind == "receiver": jgkReceiver else: jgkShot, choice)
    shown = JobSwitchChoice(receivers: some(now.receivers), sources: some(now.sources))
  # while the window has not read the counts it dims the choice; the command does not need them
  let kindChange = "command \"" & $ckClearJobCounts & "\": jobSetKind true and jobKind." & KeepOnly
  let switchChange = "command \"" & $ckJobSwitches & "\": jobReceivers or jobSources." & KeepOnly
  result[poJobShot] = OptionDoc(label: "Shot gathers", value: onOff(kind == "shot"),
    explain: "Count the files' shot gathers. Changing the gathers counted clears the stored " &
      "counts, and is asked first.", whyNot: why,
    change: kindChange)
  result[poJobReceiver] = OptionDoc(label: "Receiver gathers", value: onOff(kind == "receiver"),
    explain: "Count the files' receiver gathers. Changing the gathers counted clears the " &
      "stored counts, and is asked first.", whyNot: why,
    change: kindChange)
  const choiceNote = " It applies to the adds to come."
  for (side, files, append, overwrite, now, receivers) in [
      ("receivers", poReceiversFiles, poReceiversAppend, poReceiversOverwrite, shown.receivers,
        true),
      ("sources", poSourcesFiles, poSourcesAppend, poSourcesOverwrite, shown.sources, false)]:
    result[files] = OptionDoc(label: "by the files", value: onOff(now.isNone),
      explain: "Leave the " & side & " to the files of the add: " & byFilesWords(receivers) &
        "." & choiceNote, change: switchChange & " Send default.")
    result[append] = OptionDoc(label: "append", value: onOff(now == some(jswAppend)),
      explain: "The files' figures are added to what the " & side & "' rows hold." & choiceNote,
      change: switchChange & " Send append.")
    result[overwrite] = OptionDoc(label: "overwrite", value: onOff(now == some(jswOverwrite)),
      explain: "A row of the " & side & " ends as the add's files, built from them only." &
        choiceNote, change: switchChange & " Send overwrite.")
  result[poJobClear] = OptionDoc(label: ClearJobCountsWords & "...", explain: ClearJobCountsHelp,
    whyNot: why,
    change: "command \"" & $ckClearJobCounts & "\": jobConfirmed is ignored for an agent." &
      KeepOnly)

proc projectDocs*(st: AppState): array[ProjectOption, OptionDoc] =
  ## The window's fixed rows with their state now. A row the window does not draw now (Update
  ## when no original changed, Clear for a limit the project does not keep) still has its
  ## words. `projectRows` lists those drawn, followed by the New project rows with empty
  ## values even when New project is closed.
  let own = st.project.doc.qcLimits
  let a = st.amplitudeInEffect
  let n = st.noiseInEffect
  let crs = st.mapCrs
  let locked = st.crsLocked
  let noise = n.noiseDocs(ndSettings)
  let useProgram = "Give this group back to the program. The project no longer keeps it, and " &
    "a later change of the program's value is followed."
  result[poImportAgain] = OptionDoc(label: "Import again",
    explain: "Merge the missing originals with their saved reading choices",
    change: "command \"" & $ckImportAgain & "\": none." & KeepOnly)
  result[poUpdate] = OptionDoc(label: "Update from the original",
    explain: "Read the originals that changed again and merge them into the project (in the " &
      "background; not while the survey is being imported)",
    change: "command \"" & $ckUpdateSurvey & "\": none." & KeepOnly)
  result[poAddFolder] = OptionDoc(label: "Add a data folder...",
    explain: "Another folder of the job's seismic files",
    change: FolderChange & "add, folderPath." & KeepOnly)
  result[poSurveyClear] = OptionDoc(label: ClearSurveyWords, explain: ClearSurveyHelp,
    change: "command \"" & $ckClearSurvey & "\": none." & KeepOnly)
  result[poCrsChange] = OptionDoc(label: (if crs.isSome: "Change..." else: "Choose..."),
    explain: "Choose the system from the list of systems the coordinate library holds",
    whyNot: (if locked: CrsLockedWords else: ""),
    value: (if crs.isSome: crs.get.code else: ""),
    change: "command \"" & $ckProjectCrs & "\": crsCode." & KeepOnly)
  result[poCrsClear] = OptionDoc(label: "Clear",
    explain: "Take the system away: survey coordinates are drawn as the files give them",
    whyNot: (if locked: CrsLockedWords else: ""),
    change: "command \"" & $ckProjectCrs & "\": crsCode \"\"." & KeepOnly)
  result[poCrsGrids] = OptionDoc(label: "Datum grids...",
    explain: "See which grids are missing and where to get them",
    refused: "The user sees the missing grids here; project.survey lists them.")
  for amp in AmplitudeIn:
    let option = [poAmpCounts, poAmpVolts, poAmpPhysical][ord(amp)]
    result[option] = OptionDoc(label: ($amp).capitalizeAscii, explain: AmplitudeInHelp,
      value: onOff(st.settings.amplitudeIn == amp), refused: ProjectDocsRefusal)
  result[poUseAmplitude] = OptionDoc(label: "Use the program's", explain: useProgram,
    change: QcCommand & "qcClearAmplitude true." & KeepOnly)
  result[poClipRun] = limitOption("Clip run, samples", "The shortest run of samples at the " &
    "trace's maximum that counts as a clip: from " & $ClipRunLo & " to " & $ClipRunHi & ".",
    $a.clipRun, AmplitudeChange)
  result[poClipTolerance] = limitOption("Clip tolerance", "How far below the maximum a sample " &
    "still counts as at the maximum, as a fraction of it: " & ClipToleranceRange.words & ".",
    $a.clipTolerance, AmplitudeChange)
  result[poSpikeFactor] = limitOption("Spike factor", "A sample is a spike when it deviates " &
    "more than this factor times the RMS of its neighbours: " & PositiveLimitRange.words & ".",
    $a.spikeFactor, AmplitudeChange)
  result[poSpikeHalfWindow] = limitOption("Spike half-window, ms", "The neighbours of a " &
    "sample are those within this many milliseconds on each side: " &
    PositiveLimitRange.words & ".", $a.spikeHalfWindowMs, AmplitudeChange, "ms")
  result[poDcRatio] = limitOption("DC ratio", "A trace has a DC offset when its mean is more " &
    "than this ratio of its standard deviation: " & PositiveLimitRange.words & ".",
    $a.dcRatio, AmplitudeChange)
  result[poOutlierZ] = limitOption("Outlier z-score", "A trace is weak or noisy when its " &
    "level is more than this many robust z-scores from its record's median: " &
    PositiveLimitRange.words & ".", $a.outlierZ, AmplitudeChange)
  result[poUseNoise] = OptionDoc(label: "Use the program's", explain: useProgram,
    change: QcCommand & "qcClearNoise true." & KeepOnly)
  for choice in NoiseChoice:
    let option = [poNoiseAuto, poNoiseTime, poNoiseRadius, poNoiseSteps][ord(choice)]
    result[option] = OptionDoc(label: $choice, value: onOff(n.choice == choice),
      explain: (case choice
      of ncSteps: StepsHelp
      else: noise[ord(choice)].explain), change: NoiseChange)
  result[poFallbackBox] = OptionDoc(label: "Fallback, stations", value: $n.steps,
    unit: "stations", change: NoiseChange, explain: "The count of stations used when neither " &
    "a first-break model nor offsets are known: 0 to " & $MaxStations & ".")
  result[poTimeBox] = OptionDoc(label: "Time on the model, ms", value: $n.edgeMs, unit: "ms",
    change: NoiseChange, explain: "The traces arriving before this time on the first-break " &
    "model are left out: " & NoiseTimeRange.words & ".")
  result[poRadiusBox] = OptionDoc(label: "Radius from the source", value: $n.radius,
    unit: "offsets' length unit", change: NoiseChange, explain: "The traces nearer the source " &
    "than this are left out, in the offsets' unit: " & NoiseRadiusRange.words & ".")
  result[poStepsBox] = OptionDoc(label: "Stations either side", value: $n.steps,
    unit: "stations", change: NoiseChange, explain: "The traces within this many stations of " &
    "the source, along each receiver line, are left out: 0 to " & $MaxStations & ".")
  result[poAllLines] = OptionDoc(label: AllLinesLabel,
    explain: AllLinesHelp, value: onOff(n.allLines), change: NoiseChange)
  result[poTemplateOnly] = OptionDoc(label: TemplateOnlyLabel,
    explain: TemplateOnlyHelp, value: onOff(n.templateOnly), change: NoiseChange)
  result[poUseTolerance] = OptionDoc(label: "Use the program's", explain: useProgram,
    change: QcCommand & "qcClearTolerance true." & KeepOnly)
  result[poTolerance] = limitOption("Tolerance", "How far a trace's own header position may be " &
    "from its station's position in force before it is marked, in the survey's unit: " &
    ToleranceWords & ". 0 is the built-in default. The map's position filter shows and sets " &
    "the same value.", $st.positionToleranceSetting,
    QcCommand & "qcSetTolerance true and qcPositionTolerance." & KeepOnly, "survey unit")
  let snr = own.minSnrDb
  result[poMinSnr] = limitOption("Minimum SNR (dB)", "Set a minimum signal-to-noise ratio for " &
    "the Map's low SNR filter. The filter is available once you set a limit.",
    (if snr.isSome: $snr.get else: ""),
    QcCommand & "qcSetSnr true and qcMinSnrDb." & KeepOnly, "dB")
  result[poClearSnr] = OptionDoc(label: "Clear", explain: "Remove the project's minimum SNR.",
    change: QcCommand & "qcClearSnr true." & KeepOnly)
  let surveyWork = st.surveyWorkRefusal
  result[poSurveyClear].whyNot = surveyWork
  for (option, kind) in [(poImportAgain, ckImportAgain), (poUpdate, ckUpdateSurvey)]:
    result[option].whyNot =
      if surveyWork.len > 0: surveyWork else: st.surveyUpdateRefusal(kind)
  st.jobDocs(result)
  result[poClose] = OptionDoc(label: "Close project", explain: CloseProjectHelp,
    change: "command \"" & $ckCloseProject & "\": none." & KeepOnly)
  for option in ProjectOption:
    result[option].id = $option
    result[option].available = result[option].whyNot.len == 0
    if result[option].change.len == 0 and result[option].refused.len == 0:
      result[option].refused = ProjectDocsRefusal

func sensorDocs*(st: AppState; component: uint8;
    draftUnit = none(SensitivityUnit)): array[SensorPart, OptionDoc] =
  ## The rows of one component's sensor: its sensitivity, its unit and Remove. Remove is
  ## only drawn for a sensor that is kept. A different draft unit changes the combo
  ## label while the row's value still gives the unit in effect.
  let have = st.sensors.get(component)
  let row = have.get(SensorRow(component: component))
  let units = unitsFor(kindOf(component), st.settings.units == usImperial)
  let unit = if row.value != 0: row.unit else: units[0]
  let id = "project.sensor."
  result[spValue] = OptionDoc(id: id & "value." & $component,
    label: capitalizeAscii(sensorName(component)),
    value: (if row.value != 0: $row.value else: ""), unit: $unit, available: true,
    explain: "The sensitivity as wired, in the unit beside it, as typed: it is kept as typed " &
      "and never shown in another unit. Press Enter, or click elsewhere, to keep it.",
    change: SensorChange)
  let label = if draftUnit.isSome and draftUnit.get != unit: $draftUnit.get & " (draft)" else: $unit
  result[spUnit] = OptionDoc(id: id & "unit." & $component, label: label, value: $unit,
    available: true,
    explain: "Changing the unit keeps the number as typed; it is not converted.",
    change: SensorChange)
  result[spRemove] = OptionDoc(id: id & "remove." & $component, label: "Remove", available: true,
    explain: "Take this sensor away with all its figures: this component's raw amplitude " &
      "then has no sensor to convert with", change: SensorCommand & "sensorForget true." &
      KeepOnly)
  result[spNaturalHz] = OptionDoc(id: id & "naturalHz." & $component,
    label: "Natural frequency (Hz)",
    value: (if row.naturalHz != 0: $row.naturalHz else: ""), unit: "Hz", available: true,
    explain: NaturalHelp, change: SensorCommand & "sensorNaturalHz; " &
      "sensorClearNaturalHz true takes it away." & KeepOnly)
  result[spDamping] = OptionDoc(id: id & "damping." & $component, label: "Damping",
    value: (if row.damping != 0: $row.damping else: ""), available: true,
    explain: DampingHelp, change: SensorCommand & "sensorDamping; sensorClearDamping " &
      "true takes it away." & KeepOnly)

func constantsShown*(st: AppState; component: uint8; unit: SensitivityUnit): bool =
  ## Whether the row of `component`, shown in `unit`, has the natural frequency and damping
  ## boxes: a geophone's, or a row that holds one already.
  let row = st.sensors.get(component).get(SensorRow(component: component))
  takesConstants(component, unit) or row.naturalHz != 0 or row.damping != 0

func folderDocs*(st: AppState; i: int): array[FolderPart, OptionDoc] =
  ## The rows of data folder `i`: Remove, and Locate... when it is missing, else List.
  let p = st.project
  let id = "project.folder."
  result[fpRemove] = OptionDoc(id: id & "remove." & $i, label: "Remove", available: true,
    explain: "Remove this folder from the project's data folders. Nothing on disk is touched.",
    change: FolderChange & "remove, folderPath." & KeepOnly)
  result[fpLocate] = OptionDoc(id: id & "locate." & $i, label: "Locate...", available: true,
    explain: "Say where this folder is now; the folders that were beside it are looked for " &
      "beside it there", change: FolderChange & "locate, folderWas (the original absolute " &
      "path or path in project.dataFolders), and folderPath (where it is now)." & KeepOnly)
  result[fpList] = OptionDoc(id: id & "list." & $i, label: "List", available: true,
    explain: "List this folder in Files and show its first seismic file",
    change: "command \"" & $ckBrowse & "\": paths (the folder), showFirst true. Requires change.")
  if i >= p.folders.len or p.folders[i].state != psMissing: result[fpLocate].available = false
  else: result[fpList].available = false

func newProjectDocs*(): array[NewProjectOption, OptionDoc] =
  ## The New project controls in draw order. The rows are always read with empty values.
  ## The user's draft stays in the window, where each data folder has a Remove button and
  ## Make the project is dimmed until the name and place fit.
  result[npName] = OptionDoc(label: "Name",
    explain: "The project's name: its folder is made under this name",
    change: NewProjectChange)
  result[npPlace] = OptionDoc(label: "Made in",
    explain: "The folder the project's folder is made in",
    change: NewProjectChange)
  result[npRemove] = OptionDoc(label: "Remove",
    explain: "Remove this folder from the draft data folders",
    refused: "Only the user can remove a data folder from the draft in the New project window.")
  result[npAddData] = OptionDoc(label: "Add a data folder...",
    explain: "A folder of the job's seismic files (several can be added)",
    change: NewProjectChange)
  result[npPresets] = OptionDoc(label: "Take my display presets",
    explain: "Copy the display presets in effect into the new project",
    change: NewProjectChange)
  result[npMake] = OptionDoc(label: "Make the project",
    explain: "Make the folder, then start viewSEG again in the project",
    change: NewProjectChange)
  result[npCancel] = OptionDoc(label: "Cancel", explain: "Make nothing",
    refused: "Only the user can do this, in the New project window: a command makes nothing " &
      "until it is sent.")
  for option in NewProjectOption:
    result[option].id = $option
    result[option].available = true

func folderMissing*(st: AppState; i: int): bool =
  ## Data folder `i` is missing, so its row has Locate... and not List.
  i < st.project.folders.len and st.project.folders[i].state == psMissing

func earlierDocs*(st: AppState; s: Session; c: FileRecord; i: int): array[EarlierPart, OptionDoc] =
  ## The Apply and Forget rows for earlier output c at index i of the shown file s.
  ## Both are the user's.
  let checking = st.checkingWords(s.path)
  let fits = c.traces > 0 and c.traces == s.len
  let (given, takenOff) = st.replaceCounts(s.path, c.edits)
  let applyHelp =
    if fits and c.unconfirmed: "This file's edits become these: " & $given & " given, " &
      $takenOff & " taken off. One step: Edit > Undo takes it back"
    elif fits: "Apply the earlier output's edits to " & s.name & " by trace number, as " &
      "one step: Edit > Undo takes it back"
    elif c.traces == 0: "Not offered: how many traces the earlier output had is not " &
      "known, so its trace numbers may not be these"
    else: "Not offered: the earlier output had " & $c.traces & " traces, this file has " &
      $s.len & ", so its trace numbers are not these"
  let applyNote =
    if c.marks > 0: ". Its pick marks stay with the old content." else: ""
  let pickMarks = case c.marks
    of 0: ""
    of 1: ", including its pick mark"
    else: ", including its " & $c.marks & " pick marks"
  result[epApply] = OptionDoc(id: "project.earlier.apply." & $i, label: "Apply them to this file",
    explain: applyHelp & applyNote, available: fits and checking.len == 0,
    whyNot: (if not fits: applyHelp
    elif checking.len > 0: checking & ". Its edits wait until that is done."
    else: ""),
    refused: ProjectDocsRefusal)
  result[epForget] = OptionDoc(id: "project.earlier.forget." & $i, label: "Forget them",
    explain: "Remove what is remembered about the earlier output" & pickMarks &
      " (said in Messages)", available: true, refused: ProjectDocsRefusal)

proc optionDrawn(st: AppState; option: ProjectOption): bool =
  ## The window draws this fixed row now. Rows of a closed section are drawn once it opens.
  let own = st.project.doc.qcLimits
  let n = st.noiseInEffect
  case option
  of poImportAgain: st.inProject and st.surveyNotice.len > 0
  of poUpdate: st.inProject and st.project.offer
  of poReceiversFiles, poSourcesFiles:
    let job = st.jobCounts.job
    st.inProject and (not job.have or job.page.kind notin ["shot", "receiver"])
  of poAddFolder, poClose, poTolerance, poMinSnr, poJobShot, poJobReceiver,
      poReceiversAppend, poReceiversOverwrite, poSourcesAppend, poSourcesOverwrite, poJobClear:
    st.inProject
  of poUseTolerance: st.inProject and own.hasPositionTolerance
  of poClearSnr: st.inProject and own.minSnrDb.isSome
  of poSurveyClear: st.inProject and st.project.surveyHeld
  of poCrsClear: st.mapCrs.isSome
  of poCrsGrids: st.crsLocked and st.surveyMissingGrids.len > 0
  of poUseAmplitude: st.inProject and own.hasAmplitude
  of poClipRun..poOutlierZ: st.inProject
  of poUseNoise: st.inProject and own.hasNoise
  of poNoiseAuto..poNoiseSteps, poAllLines, poTemplateOnly: st.inProject
  of poFallbackBox: st.inProject and n.choice == ncAuto
  of poTimeBox: st.inProject and n.choice == ncTime
  of poRadiusBox: st.inProject and n.choice == ncRadius
  of poStepsBox: st.inProject and n.choice == ncSteps
  of poCrsChange, poAmpCounts..poAmpPhysical: true

iterator projectRows*(st: AppState): OptionDoc =
  ## The Project controls in draw order for the agent's named read, followed by the New
  ## project rows even when New project is closed. All New project row values are empty.
  ## Sensor rows give the units in effect. Close project gives the reason for a refusal.
  var fixed = st.projectDocs
  let closeWhy = st.projectCloseRefusal
  fixed[poClose].whyNot = closeWhy
  fixed[poClose].available = closeWhy.len == 0
  let shown = st.shownFile(st.findPanel(MainPanel))
  if shown >= 0:
    let s = st.sessions[shown]
    for i, c in st.earlierOf(s.path):
      let rows = st.earlierDocs(s, c, i)
      for part in EarlierPart: yield rows[part]
  for option in poImportAgain..poUpdate:
    if st.optionDrawn(option): yield fixed[option]
  if st.inProject:
    for i in 0 ..< st.project.doc.data.len:
      let rows = st.folderDocs(i)
      yield rows[fpRemove]
      yield (if st.folderMissing(i): rows[fpLocate] else: rows[fpList])
    yield fixed[poAddFolder]
    if st.optionDrawn(poSurveyClear): yield fixed[poSurveyClear]
  for option in poCrsChange..poAmpPhysical:
    if st.optionDrawn(option): yield fixed[option]
  for c in st.presentComponents:
    let rows = st.sensorDocs(c)
    yield rows[spValue]
    yield rows[spUnit]
    var unit = unitsFor(kindOf(c), st.settings.units == usImperial)[0]
    let have = st.sensors.get(c)
    if have.isSome:
      let row = have.get
      if row.value != 0: unit = row.unit
    if st.constantsShown(c, unit):
      yield rows[spNaturalHz]
      yield rows[spDamping]
    if have.isSome: yield rows[spRemove]
  for option in poUseAmplitude..ProjectOption.high:
    if st.optionDrawn(option): yield fixed[option]
  for row in newProjectDocs(): yield row
