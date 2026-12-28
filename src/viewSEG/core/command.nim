## The commands: every user intent, and where it came from.
##
## A `Command` is the only way the UI or an agent changes the state (`apply` in
## `core/state`); `CommandKind` names each one and `CommandOrigin` says who gave it.

import std/[options, strutils]
from processSEG/qc/amplitude import AmplitudeParams
from mapkinds import ColourBy, TemplateShape
from records/pickstore import PickVerdict
from app/reopenchoices import ReopenField
import agentlevels, analysis, compare, components, crsdef, cutgather, displaypresets, edits,
  inspector, jobs,
  join, mapstate, mapview, noisearea, openchoice, outputbinary, outputnames, outputtext, panels,
  plotcursor, processing, project, qclimits, receivergather, references, selection, session,
      settings,
  shotlayout, shotlog, shotlogsps, spectra, survey, tracerules, tracetable, underlays, vibprofile,
  viewport, windowbook

const
  CsvSurveyRefusal* =
    "A survey must use SPS or SEG P1 files, so CSV tables cannot be read as a survey."
      ## The refusal for a CSV table submitted as a survey file.

func csvSurveyPath*(path: string): bool =
  ## Whether the path ends in the CSV extension, regardless of case.
  path.toLowerAscii.endsWith(".csv")

func hasCsvSurveyFile*(files: seq[JoinFile]): bool =
  ## Whether any request entry names a CSV file.
  for f in files:
    if f.path.csvSurveyPath: return true

type
  SurveyRefusal* = enum ## Why a new survey operation must wait.
    srfNone             ## a survey operation can start
    srfWorking          ## survey work or a database import is running
    srfChecking         ## the project is checking for a survey in its database

  TemplateEdit* = object                         ## Supplied values overlay the generated spread template.
    shape*: Option[TemplateShape]                ## lines × channels or a distance box
    lines*, channels*: Option[int]               ## patch size, bounded to the Map window's limits
    inlineHalf*, crosslineHalf*: Option[float64] ## box half-widths in survey units

  FoldLayerChoice* = enum ## The fold layer to select in the Map window.
    flOff = "off"
    flPreplot = "pre-plot"
    flActual = "actual"
    flDifference = "difference"

  FoldEdit* = object                 ## Changes to the fold display and the project bin sizes.
    layer*: Option[FoldLayerChoice]  ## off, pre-plot, actual or difference
    stored*: Option[bool]            ## use the project's stored fold
    along*, across*: Option[float64] ## bin sizes in survey units, or zero for natural bins
    offsets*: Option[string]         ## ascending offset class edges, or empty for all offsets
    offsetClass*: Option[int]        ## one-based class, or zero for all
    sectors*: Option[int]            ## 2 to 36 azimuth sectors, or zero for none
    sector*: Option[int]             ## one-based sector, or zero for all

  MapColourSide* = enum ## The stations selected for colouring.
    mcsReceivers = "receivers"
    mcsSources = "sources"

  MapColourComponent* = enum ## The traces counted in the map's station colours.
    mccAll = "all traces"
    mccHydrophone = "hydrophone"
    mccVertical = "vertical"
    mccInline = "inline"
    mccCrossline = "crossline"

  MapOptionEdit* = object         ## A partial edit of the Map window's saved options.
    spreadTemplate*: TemplateEdit ## lines, channels and the box, each optional
    fold*: FoldEdit               ## layer, bins, offsets and sectors, each optional
    colourBy*: Option[ColourBy]   ## off, faults, mean RMS or mean SNR
    colourSide*: Option[MapColourSide]
      ## receivers or sources
    colourComponent*: Option[MapColourComponent]
      ## all traces, or one component
    folderShots*: Option[bool]    ## mark the survey's sources with a file in the listed folder

  ReportWindow* = enum ## Which window's report options to set.
    rwQuality = "quality"
    rwMissing = "missing"

  ReportOptions* = object ## Folder scan choices the report window keeps.
    folder*: string       ## the folder to scan, or "" to clear it
    subfolders*: bool     ## include folders inside the chosen folder
    untold*: UntoldKind   ## how to treat files whose kind cannot be told

  NoiseOptionChoice* = enum ## The command and settings-file names of the noise area choices.
    nocAuto = NoiseChoiceNames[ncAuto]
    nocTime = NoiseChoiceNames[ncTime]
    nocRadius = NoiseChoiceNames[ncRadius]
    nocSteps = NoiseChoiceNames[ncSteps]

  NoiseOptions* = object       ## The global noise exclusion options set by the command.
    choice*: NoiseOptionChoice ## how the area is set
    edgeMs*: float64 = 100.0   ## the fixed time on the first-break model, in milliseconds
    radius*: float64 = 500.0   ## distance from the source in the offsets' unit

  ComponentColourOptions* = object
    ## The four component colours as hex text (`geometry.parseColor`).
    hydrophone*, vertical*, inline*, crossline*: string

  NamePatternAction* = enum
    ## What a name-pattern command does.
    npaSave = "save"
      ## add the pattern, or replace the one with the same label, case ignored
    npaDelete = "delete"
      ## forget the pattern named
    npaChoose = "choose"
      ## use the pattern named; an empty name is today's naming

  OutputTextAction* = enum
    ## What an output-text command does.
    otaSave = "save"
      ## add the template, or replace the one with the same name, case ignored
    otaDelete = "delete"
      ## forget the template named
    otaChoose = "choose"
      ## use the template named; an empty name makes Output write the viewSEG default
      ## text header (a slice by shot log writes its own header)

  OutputBinaryAction* = enum
    ## What an output-binary command does.
    obaSave = "save"
      ## add the set, or replace the one with the same name, case ignored
    obaDelete = "delete"
      ## forget the set named
    obaChoose = "choose"
      ## use the set named; an empty name sets no binary header value

  ShotImportAnswer* = enum
    ## The user's answer when an imported shot log lacks shots the table holds.
    siaRemove = "remove" ## delete those shots with their results
    siaKeep = "keep"     ## leave them in the table
    siaCancel = "cancel" ## import nothing

  TraceRulesAction* = enum ## The operations of the Trace rules window.
    traRemove              ## Remove the selected entries.
    traSetOn               ## Switch the selected entries on.
    traSetOff              ## Switch the selected entries off.
    traUndo                ## Restore the previous rule lists.
    traRedo                ## Restore the rule lists of the last undone rule edit.

  CommandKind* = enum
    ckOpen = "open"                      ## open files (one interactive job each) and keep them open
    ckBrowse = "browse"                  ## list files and folders in the file list
    ckShowFile = "show file"             ## show a file in a panel, in place of the one it shows
    ckShowTrace = "show trace"           ## show a trace of a file (a message names it), selected
    ckClose = "close"                    ## close an open file
    ckCancelJob = "cancel job"           ## stop a running job, or one that waits
    ckReorderJob = "reorder job"         ## move a waiting job in its lane's queue
    ckRemoveJob = "remove job"           ## cancel a waiting project open or grid count, or clear history
    ckGather = "go to gather"            ## show another gather of the file a panel shows
    ckView = "view"                      ## what a panel's plot shows (zoom, pan, size)
    ckDisplay = "display"                ## how a panel's layer 0 is drawn
    ckHeader = "display header"          ## the rows of a panel's display header
    ckSort = "sort"                      ## the order of a panel's traces
    ckFilter = "trace filter"            ## which of the record's traces a panel shows
    ckProcessing = "processing"          ## the filters a panel's traces go through, raw or processed
    ckReverseAll = "reverse all"         ## reverse the polarity of every trace of a panel, or not
    ckBack = "back"                      ## a panel's view before the last gesture
    ckSettings = "settings"              ## replace the settings
    ckExportSettings = "export settings" ## write the settings to a file of the user's
    ckImportSettings = "import settings" ## take settings in from such a file
    ckResetSettings = "reset settings"   ## back to the defaults
    ckRememberPlace = "remember place"   ## a file picker was used in a folder
    ckLayout = "window layout"           ## how the windows are arranged now
    ckSaveLayout = "save layout"         ## keep the arrangement under a name
    ckLoadLayout = "load layout"         ## arrange the windows as a layout file says
    ckExportLayout = "export layout"     ## write the arrangement to a file of the user's
    ckImportLayout = "import layout"     ## load such a file and keep it among the layouts
    ckExportLog = "export messages"      ## write the messages to a file of the user's
    ckEdit = "edit traces"               ## kill or restore traces, reverse their polarity or not
    ckOwnFilter = "own filter"           ## set or remove a trace's own frequency filter
    ckTimeShift = "time shift"           ## set or remove a trace's time shift
    ckUndoEdit = "undo edit"             ## take back the newest change to the edits of a panel's file
    ckRedoEdit = "redo edit"             ## make the change to its edits undone last again
    ckClearEdits = "clear edits"         ## take every edit of a panel's file away
    ckExportEdits = "export edits"       ## write the edits of a panel's file to a file of the user's
    ckImportEdits = "import edits"       ## take in edits for a panel's file from such a file
    ckFileMemory = "list file memory"    ## read what is remembered about files, for its window
    ckForgetFiles = "forget files"       ## remove what is remembered about some files
    ckLookDatabase = "look at records database"
      ## read what the records database holds and its compaction plan, for File memory
    ckCompactDatabase = "remove old records"
      ## remove what the plan shown names; the file keeps its size and reuses the space
    ckHover = "hover"                    ## the trace under the cursor
    ckSelect = "select"                  ## change the selected traces
    ckClearSelection = "clear selection" ## no trace selected
    ckLoadSurvey = "load survey"         ## read SPS or P1 files into the survey
    ckUnloadSurvey = "unload survey"     ## take a survey file's layer out of the survey
    ckMapView = "map view"               ## what the map shows (zoom, pan, size)
    ckMapBack = "map back"               ## the map's view before the last gesture
    ckMapFilters = "map filters"         ## set and keep which filters the Map window shows
    ckFollowLatest = "follow latest"
      ## set and keep Follow the latest file in the File menu and the Files window
    ckMapOptions = "map options"
      ## set and keep the map's spread template, fold, station colours and folder shots
    ckNoiseOptions = "noise options"     ## set and keep the program's noise exclusion options
    ckHeadersOptions = "headers options" ## set and keep the Headers window's saved options
    ckShotLogOptions = "shot log options"
      ## set and keep how the Shot log window follows the plot
    ckComponentColours = "component colours"
      ## set and keep the four component colours
    ckMapLayer = "map layer"             ## show or hide a layer of the map
    ckSelectPoints = "select points"
      ## Change the map's point selection and its traces, including points on hidden layers.
      ## Points with missing layers or out-of-range indexes are skipped and counted in the
      ## agent reply. If every point is skipped, the selection stays as it was.
    ckHoverPoints = "hover points" ## the points under the map's pointer, and their traces
    ckShowPoints = "show points' record" ## show the record of the traces recorded at map points
    ckSelectShotRows = "select shot log rows"
      ## choose rows of the shot table: their points on the map are selected, and with
      ## `shotTraces` the traces of the file shown that belong to those shots, the first shown
    ckJoin = "join geometry" ## import a survey: on the map, matched to a file's traces
    ckSelectUnmatched = "select unmatched"
      ## select the traces a join left unmatched
    ckSurveyDraft = "edit survey reading"
      ## Set or forget one Import survey row's SPS choices.
    ckSurveyUnits = "read survey units"
      ## read what survey files' headers say of their unit, for the import's window
    ckChooseUnit = "choose unit"
      ## the unit of a survey's or a seismic file's coordinates, chosen by hand or taken back
    ckChooseCrs = "choose crs"
      ## the coordinate system of a survey file, chosen by hand (by its code) or taken back
    ckRetry = "retry" ## open, read or list again what does not answer
    ckStopReading = "stop reading" ## leave a panel's read that does not answer
    ckPrepare = "prepare" ## the file the user is likely to step to next
    ckOpenPair = "open pair"
      ## show the other file of a vibrator signature file's sweep (a `.dat`'s `.vib`, a
      ## `.vib`'s `.dat`) in the panel, in place of the one it shows; searched for when the list
      ## does not know it
    ckInspect = "headers shown" ## what the Headers window has on screen, to be read for it
    ckSpectrum = "open spectrum" ## an FFT window of traces: their amplitude spectrum, raw and processed
    ckSpectrumDisplay = "spectrum display"
      ## how a spectrum window shows its spectrum, over which time; the live panel frozen or not
    ckCloseSpectrum = "close spectrum" ## close an FFT window
    ckSpectrumPanel = "spectrum panel" ## the live spectrum panel on screen, or not
    ckAuxWindow = "aux window"
      ## the Aux window open or closed: its panel then shows the auxiliary traces of the
      ## record the Seismic window shows, or nothing
    ckSpectrumCursor = "spectrum cursor"
      ## hold a spectrum window's cursor at a frequency bin and curve, or let it go
    ckStepTrace = "step trace"
      ## select the next or previous trace of the record shown (Alt + arrow)
    ckOpenPlot = "open plot" ## New plot: an analysis window of traces (a spectrogram, ...)
    ckPlotDisplay = "plot display" ## an analysis window's settings, frozen or not
    ckPlotCursor = "plot cursor" ## where an analysis window's cursor is held
    ckClosePlot = "close plot" ## close an analysis window
    ckDisplayPreset = "display preset"
      ## draw a panel as a named display says; keep, rename or forget one
    ckNamePattern = "name pattern"
      ## save a file-name pattern into the project, delete one by its label,
      ## or choose one (an empty label is today's naming)
    ckOutputText = "output text"
      ## save a SEG-Y text header template into the project, delete one by its
      ## name, or choose one (an empty name makes Output write the viewSEG default
      ## text header; a slice by shot log writes its own header)
    ckOutputBinary = "output binary"
      ## save a SEG-Y binary header set into the project, delete one by its
      ## name, or choose one (an empty name sets no binary header value)
    ckTheme = "theme" ## the theme the program is drawn in, as Window > Theme picks it
    ckUiSize = "size"
      ## the size of text and icons, as Window > Size picks it
    ckIdleDraw = "idle draw"
      ## draw a few times a second when nothing is changing, or every refresh.
      ## On by default. For this run only; Window > Draw less often when idle keeps it.
    ckNewProject = "new project"
      ## Make a project folder and restart viewSEG in the new project.
    ckOpenProject = "open project"
      ## Restart viewSEG in the selected project, given by its folder or project.nif.
    ckCloseProject = "close project"
      ## Restart viewSEG in the default project. With the default already open, do nothing.
    ckBackupDatabase = "backup database"
      ## copy the open project's records database into the project folder as records.vsdb
    ckImportDatabase = "import database"
      ## replace the open project's local records database with the folder's copy
    ckProjectFolder = "project folder"
      ## add or remove a data folder of the project open, or say where a missing one is now
    ckProjectCrs = "project crs"
      ## the project's coordinate system, by its code, or taken away (a code of ""): kept in the
      ## project; for this run only when none is open. A
      ## projected or latitude/longitude system of the Earth only
    ckClearSurvey = "clear survey"
      ## take the imported survey away: the open files' traces have their own
      ## coordinates again, the map its survey files out, the project (if open)
      ## no survey. Clear survey is refused while an import runs.
      ## Ask again after the import finishes.
      ## The original files are kept as they are.
    ckUpdateSurvey = "update survey"
      ## merge the changed originals into the survey held here
    ckImportAgain = "import survey again"
      ## merge the listed originals when the project has no survey on this computer
    ckReopen = "reopen"
      ## open a file again with other options (its standard, its headers all checked,
      ## two's-complement mantissas, mapped or not), in the panels that show it
    ckVendorMap = "vendor map"
      ## the project's vendor map: a map's name, "automatic" or "none" (a project must be open)
    ckReloadVendors = "reload vendor maps"
      ## read the vendor header maps again (the project's, the user's, the program's, the
      ## environment's): files open show the new decode
    ckListReferences = "list references"
      ## read the project's reference archive
    ckStoreReference = "store reference"
      ## store a trace (as recorded, reversed when the trace is), cut to a time window, as a named reference
    ckGenerateReference = "generate reference"
      ## make a sweep with processSEG and store it as a named reference
    ckPilotReference = "reference from record"
      ## store a rule as a named reference: a trace of the record (an auxiliary
      ## one, or a numbered one) and a window of it, taken from each record
      ## when the reference is the chosen one
    ckPilotPreview = "reference from record preview"
      ## ask for the trace a rule would take from the record on show (the
      ## Generate dialog's preview); read off the UI thread
    ckSelectReference = "select reference"
      ## the reference the plots use; "" is none (a correlation draws nothing;
      ## a vibrator signature uses the recorded reference, or the aux reference)
    ckDeleteReference = "delete reference"
      ## remove a reference from the archive in force
    ckRenameReference = "rename reference"
      ## give a reference another name (a name already used is refused)
    ckViewReference = "view reference"
      ## open a reference in its own window: samples against time, and its
      ## amplitude spectrum. The file under QC stays open
    ckCloseRefView = "close reference view"
      ## close that window
    ckSetCompare = "set compare"
      ## copy one trace into compare slot A or B. The slot keeps that copy:
      ## it does not follow the plot, the selection or the file. Filling the
      ## second slot opens the compare window
    ckClearCompare = "clear compare"
      ## clear compare slot A, B, or both
    ckSwapCompare = "swap compare"
      ## swap compare slots A and B
    ckCompareDisplay = "compare display"
      ## what the compare window draws, and how B is aligned
    ckCompareWindow = "compare window"
      ## open or close the compare window
    ckCorrelate = "correlate"
      ## show the correlated record of the file the Seismic window shows, or the raw one
    ckTreatAs = "treat as"
      ## force the kind of recording and the order of the traces a file is treated as, or give
      ## them back to what is told from the file; remembered for the file (an agent's at change:
      ## for the session only)
    ckFileAuxMark = "file aux mark"
      ## mark an auxiliary trace position of a file for correlation (with its shift), make it
      ## explicitly not marked, or forget the mark; remembered with the file's edits
    ckProjectAuxMark = "project aux mark"
      ## mark an auxiliary trace position for correlation in every file of the project (with
      ## its shift), or forget the mark; kept in the project
    ckSubfolders = "subfolders"
      ## the file list includes the subfolders' files, or not; the folder is listed again
    ckReportOptions = "report options"
      ## set and keep the folder scan options for Missing traces or Trace quality
    ckVibProfile = "vibrator profile"
      ## keep these settings as the project's vibrator QC profile
    ckQcLimits = "qc limits"
      ## keep amplitude limits, noise exclusion, header-position tolerance or a minimum SNR
      ## in the project, or clear a named part. A part not named is left as stored. Clearing
      ## drops its fields. The reply to a change says, in `sentence`, that stored job counts stay
    ckVibWeights = "vibrator weights"
      ## keep these as the project's vibrator QC job weights
    ckStationMove = "station move"
      ## say that a receiver station sits at another position (from a time on), or take that
      ## move away; kept in the project, never written into a survey or seismic file
    ckTraceRule = "trace rule"
      ## say that a receiver's component is reversed, killed, excluded from the plot's
      ## filters or filtered from a record on, or take such a rule away; kept in the project,
      ## never written into a seismic file
    ckTraceRulesAction = "trace rules action"
      ## Change a group of selected trace rules, or undo or redo the newest rule step.
      ## The Trace rules window supplies the revision it is showing.
    ckSensor = "sensor"
      ## type the sensitivity of the sensor of one component (as wired, in the unit it was
      ## typed in), or take that row away; kept in the project, for the amplitude readout in
      ## physical units
    ckOwnPosition = "own position"
      ## read the position a trace's own header gives its receiver, as the file has it on disk,
      ## off the UI thread, for the station move's choice; changes nothing
    ckPickVerdict = "pick verdict"
      ## keep an agent's verdict on the program's first-break pick of one trace of the record a
      ## panel shows, or its own pick (an override), with the reason; the program adds its
      ## own numbers. Kept in the project's records database; a second verdict on the trace
      ## replaces the first
    ckHandPick = "hand pick"
      ## Keep or remove the user's first-break picks on the traces a panel shows.
    ckReceiverGather = "receiver gather"
      ## collect one receiver station's trace from every listed seismic file into one record
      ## held in memory, for looking at; read-only, nothing is written, on a job
    ckCmpGather = "cmp gather"
      ## Collect a fold-map bin into one record in memory, ordered by offset, on a job.
    ckImportShotLog = "import shot log"
      ## read a shot log and keep it; merged by time into the shot table when the project is
      ## open and writable: shots of the table the file lacks wait for the user's Remove or Keep,
      ## unless the import gives its own (`logAnswer`). A project whose database cannot be
      ## opened keeps the file for this run only
    ckAnswerShotImport = "answer shot import"
      ## the user's answer to an import's open question: remove the table's shots the file
      ## lacks, keep them, or cancel the import; the user's alone (an agent gives its answer
      ## with its import, `logAnswer`)
    ckClearShotLog = "clear shot log"
      ## empty the shot table (a read under way is cancelled); a writable project's table
      ## is emptied in its database; a table for this run only is cleared and the project's
      ## stored shot log is not changed; the log files the user imported are not touched
    ckEditShotCell = "edit shot log cell"
      ## write one cell of the shot table; a table held for this run only is not edited
    ckUndoShotEdit = "undo shot log edit"
      ## put back the text a cell of the shot table had before the last edit
    ckShotLayout = "shot log layout"
      ## keep how the shot table's grid is laid out (its columns'
      ## order, widths and visibility, and its sort); a writable project keeps it
    ckRedoShotEdit = "redo shot log edit"
      ## apply again a shot-log cell edit that was undone
    ckAddLeap = "add leap second"
      ## add a leap second at the first of a month, after the last entry
    ckRemoveLeap = "remove leap second"
      ## remove the last leap second, when it was added here
    ckReloadLeaps = "reload leap seconds"
      ## read the leap-second file again
    ckResetLeaps = "reset leap seconds"
      ## the leap-second table shipped with the program
    ckCutGather = "slice by shot log"
      ## slice the continuous recording the Seismic window shows into one record per shot of
      ## the shot table, and write them to a new file, on a job
    ckExportShotSps = "export SPS"
      ## write the shots of the project's shot table, with its cell edits, as an SPS file of
      ## source points, on a job; an existing file is never replaced, an empty table is
      ## refused
    ckUnderlay = "underlay"
      ## an underlay under the map (a GeoTIFF): add, remove, show or hide, set its opacity,
      ## move it up or down, choose or clear its coordinate system, or find a file that moved.
      ## An underlay is named by the absolute path it was added with. Below keep an agent
      ## cannot change an underlay the project keeps and its own underlays last the session;
      ## at keep an agent's fade or hide lasts the session, its add, move, remove and Find
      ## are kept.
    ckWindows = "window settings"
      ## the windows' job settings (the Files window's sort order, filter text, controller
      ## and vibrator, the Records and Trace rules windows' sort orders, the Output
      ## window's write choices, the Slice dialog's choices, and a map layer's size scale
      ## and show tick, which only an open project keeps), kept in the layout. A Slice file
      ## name with a folder separator or over 255 bytes is refused in words and the name
      ## stays. A map layer's scale outside 0.25 to 8 (the marks' outside 0.25 to 3), one
      ## that is not a number, a layer given twice or a list over 64 is refused in words
      ## and nothing of that command is taken. A file outside the project is not written
    ckAddJobCounts = "add job counts"
      ## add the selected files of a ready preview to the open project's job counts,
      ## each counted once as it is when pressed. Every add is asked first, an append as
      ## an overwrite. An agent cannot confirm it itself
    ckClearJobCounts = "clear job counts"
      ## clear the open project's job counts in one transaction. Survey stations, the
      ## shot log and the preplots stay. Asked first. An agent cannot confirm it itself
    ckJobSwitches = "job switches"
      ## choose the receiver and source switches, append or overwrite, of the job-count
      ## adds to come in the open project. Session only
    ckAgentLevel = "agent level"
      ## set how far agent control may go: look, change, keep or write. Only a window
      ## gives it; an agent cannot raise or lower the level
    ckRunMissing = "run missing traces"
      ## check the Missing traces window's folder with its options, as its Run button does
    ckRunQuality = "run trace quality"
      ## measure the Trace quality window's folder with its options, as its Run button does
    ckRunVibratorQc = "run vibrator qc"
      ## list a folder's vibrator signature files and judge every one against the project's
      ## vibrator QC configuration, as the Vibrator QC window's Run button does

  HandPick* = object         ## A pick on a survey-wide trace of the displayed record.
    trace*: int              ## Survey-wide trace id.
    fileMs*: Option[float64] ## Time on the source trace, or none to remove the pick.

  Command* = object
    ## A user intent: the only way the UI changes the state.
    origin*: CommandOrigin
      ## where it came from: a window unless agent control says so
    processingToggleRaw*: bool
      ## Toggles Raw on the panel using its current filters.
    processingForSession*: bool
      ## A spectrum window changes Aux for this session.
    listOnly*: bool
      ## Repeat a listing without opening any named survey files.
    projectDrop*: bool
      ## Set by the window for a user's drop. A single dropped project can be opened.
    overwriteIndex*: bool
      ## Set by the window's "Overwrite index" for a `ckStoreReference` or
      ## `ckGenerateReference` whose archive index cannot be read or is damaged:
      ## a new index holding that reference replaces it. Ignored for an agent.
    newProjectAttempt*: int
      ## The New project window submission to answer. Zero requests no window reply.
    stopsWork*: bool
      ## A project change the user agreed to, knowing it stops writing work: it is
      ## not asked about again. No agent sets it.
    reopenHidden*: set[ReopenField]
      ## Reopen dialog metadata. Retains values for format-specific options absent from the UI.
    resetOptions*: bool
      ## Set by a Vibrator window's Reset options, and by "Use this window's" in Limits...,
      ## for its `ckPlotDisplay`: on a sweep, the project takes every limit and the QC window
      ## the command gives (Reset: the built-in ones), also where the window had them.
    case kind*: CommandKind
    of ckOpen, ckBrowse, ckLoadSurvey:
      paths*: seq[string]
        ## relative or absolute: one file opens once, however it is named
      showFirst*: bool ## ckBrowse: show the first file found in the main panel
      atStart*: bool ## ckBrowse: the paths supplied when the program started
      quiet*: bool
        ## ckBrowse: a folder that is not there (any more) is said quietly, not
        ## as an error (the folder listed last, listed again at start)
    of ckClose: file*: SessionId
      ## the open file's id
    of ckCancelJob, ckRemoveJob:
      job*: JobId ## the job's id
      queuedOnly*: bool ## ckRemoveJob: keep a finished job when removing from Waiting
    of ckReorderJob:
      reordered*: JobId ## the job's id
      position*: int ## 0 runs next
    of ckHandPick:
      pickPanel*: PanelId ## Panel showing the traces.
      handPicks*: seq[HandPick] ## A gesture's picks or removals.
    of ckGather, ckView, ckDisplay, ckHeader, ckSort, ckReverseAll, ckBack, ckShowFile,
        ckShowTrace, ckEdit, ckUndoEdit, ckRedoEdit, ckClearEdits, ckExportEdits, ckImportEdits,
        ckFilter, ckRetry, ckStopReading, ckPrepare, ckProcessing, ckDisplayPreset, ckOwnFilter,
        ckTimeShift, ckOpenPair, ckCorrelate, ckHover, ckPickVerdict:
      panel*: PanelId ## the panel's id (1: the Seismic window; 0 retries the folder)
      gather*: int ## ckGather: index into the file's gathers
      path*: string
        ## ckShowFile, ckShowTrace: the file to show; ckPrepare: the next; ckOpenPair: the
        ## signature file whose partner is wanted ("": the file the panel shows)
      traceIndex*: int ## ckShowTrace: the trace's index (in its record)
      recordIndex*: int ## ckShowTrace: the SEG-D record it counts in; -1: the file
      listFolder*: bool ## ckShowFile: the file list lists its folder too
      view*: Viewport ## ckView: what the panel's plot shows now
      remember*: bool ## ckView: a gesture starts; keep the view it replaces for back
      display*: DisplaySettings ## ckDisplay: how layer 0 is drawn
      header*: HeaderChoice ## ckHeader: the display header's rows
      order*: seq[SortKey] ## ckSort: layer 0's keys, the first first; empty: the file's order
      reverse*: bool ## ckReverseAll: every trace of layer 0 reversed, or none
      edit*: TraceEdit ## ckEdit: killed, or reversed
      edited*: seq[int]
        ## ckEdit, ckOwnFilter, ckTimeShift: survey-wide ids of traces of the panel's file
      on*: bool ## ckEdit, ckOwnFilter, ckTimeShift: given (true) or taken away
      alsoDrop*: set[TraceEdit]
        ## ckEdit: other edits taken away with `edit` in the same step, when `on` is false
      alsoFilter*: bool
        ## ckEdit: the trace's own filter taken away in the same step, when `on` is false
      alsoShift*: bool
        ## ckEdit: the trace's own time shift taken away in the same step, when `on` is false
      filter*: TraceFilter ## ckFilter: layer 0's traces (seismic, auxiliary, components)
      listPath*: string
        ## ckExportEdits, ckImportEdits: the list's file (`.nif`, or `.csv`)
      replaceEdits*: bool
        ## ckImportEdits: the file's edits become the list's, what it has that
        ## the list does not taken off (one step), instead of the list's added
      processing*: Processing
        ## ckProcessing: layer 0's filters (DC removal, pass band, notches),
        ## shown raw or processed, the auxiliary traces filtered or not;
        ## ckOwnFilter: the trace's own frequency filters (raw and aux are not used)
      filterPlace*: FilterPlace
        ## ckOwnFilter: after the plot's filters, or instead of them
      ms*: float64
        ## ckTimeShift: the shift in milliseconds, positive later; snapped to the
        ## sample interval. 0, or absent, or `on` false, takes the shift away
      presetAction*: PresetAction
        ## ckDisplayPreset: draw the panel as the preset says (its orientation
        ## kept), save the panel's display under the name (replacing a preset
        ## so named), rename the preset, or delete it
      presetName*: string ## ckDisplayPreset: the preset's name, in any case
      presetNewName*: string ## ckDisplayPreset: the new name, to rename
      correlate*: bool
        ## ckCorrelate: true shows the correlated record of the file the Seismic
        ## window shows; false shows the raw record and closes the derived view
      trace*: int
        ## ckHover: survey-wide trace id; -1 for none; ckPickVerdict: the survey-wide id of
        ## the trace judged (required, from the `picks` part), in the record the panel shows
      verdict*: PickVerdict
        ## ckPickVerdict: `good` or `bad` (of the program's pick), `cannot judge`, or `none`
        ## (an override alone)
      pickMs*: Option[float64]
        ## ckPickVerdict: the trace's break as the agent picks it (an override), in file time
        ## (ms, as the `pickMs` column; never with the plot's shifts); absent for none. A
        ## verdict without it takes an earlier override away
      reason*: string
        ## ckPickVerdict: what the trace shows that the verdict or override rests on (cut to
        ## 256 bytes, still nonblank after cleaning); an override's thresholds are said here
    of ckSelect:
      traces*: seq[int] ## survey-wide trace ids
      mode*: SelectMode ## how they change the selection
      all*: bool
        ## true: `traces` is every trace the Seismic window shows (the Seismic / Aux choice
        ## and the hidden killed traces applied), whatever `traces` says (Edit > Select all)
    of ckClearSelection, ckResetSettings, ckFileMemory, ckLookDatabase: discard
    of ckCompactDatabase:
      planRevision*: int ## the plan the user was shown (`RecordsPage.planRevision`)
    of ckForgetFiles:
      forget*: seq[string]
        ## the store's documents (`FileRecord.doc`) whose files are forgotten
    of ckSettings: settings*: Settings
    of ckExportSettings, ckImportSettings, ckLoadLayout, ckExportLayout, ckImportLayout,
        ckExportLog:
      docPath*: string ## the file written or read
    of ckRememberPlace:
      placeName*: string ## the picker's stable name
      placePath*: string ## the folder it was used in
    of ckShotLayout:
      slogLayout*: ShotLayout
        ## how the shot table's grid shows it, kept with a writable project
    of ckLayout: arrangement*: string ## the toolkit's layout text
    of ckSaveLayout: layoutName*: string
      ## the name to keep it under
    of ckTheme: theme*: string
      ## the theme file's name, as Window > Theme lists them (`tokyo-night`,
      ## without `.toml`); "" follows the system (Everforest Dark or Light)
    of ckUiSize: uiSize*: UiSize
      ## `uiAutomatic` follows the desktop, else the size held on every screen
    of ckIdleDraw: idleDraw*: bool
      ## true draws a few times a second when idle; false draws every refresh
    of ckReopen:
      reopenPath*: string
        ## the file: one open is closed and opened again in the panels that
        ## show it; another is opened and shown in the Seismic window
      openChoice*: OpenChoice
        ## the options it is opened with from now on, this run (the defaults
        ## detect everything; given in part, the rest are the defaults)
      reopenAll*: bool
        ## a signature file's options (`openChoice.signature`) for every file of its kind in
        ## the listing, this run only
    of ckUnloadSurvey: layer*: SurveyLayerId
      ## the survey layer's id
    of ckMapView:
      mapView*: MapView ## what the map shows now
      mapRemember*: bool ## a gesture starts: keep the view it replaces for back
    of ckMapBack: discard
    of ckMapFilters:
      mapFilters*: set[MapFilter] ## the whole enabled set, by name, or [] to clear it
    of ckFollowLatest:
      followLatest*: bool ## Required. True starts following the newest ready file at once.
    of ckMapOptions:
      mapOptions*: MapOptionEdit
        ## Optional spreadTemplate, fold, colourBy, colourSide, colourComponent and folderShots.
        ## A nested object also keeps each field left out. Fold bins are 0 for natural, or
        ## from 1e-6 to 1e12 in survey units for agents. The project keeps the sizes.
        ## Use 0 for all offset classes or azimuth sectors.
        ## A pick past the classes or sectors in effect is refused. Setting one clears the other.
        ## Two picks above zero are refused. A zero beside a pick is accepted.
        ## Stored fold turns the recorded fold on when no layer is named and no fold layer is on.
    of ckNoiseOptions:
      noiseOptions*: NoiseOptions ## choice, edgeMs and radius (omitted fields stay)
    of ckHeadersOptions:
      headersOptions*: HeadersView
        ## tab, traceTab, followPointer, asDisplayed, columns, tableFields and tableScope
        ## (omitted fields stay; a list given replaces the whole list). Description is always
        ## among the columns; tableFields are field names as the trace table's, none twice
    of ckShotLogOptions:
      shotLogOptions*: ShotLogView ## followPlot, the Shot log window's tick (left out, it stays)
    of ckComponentColours:
      componentColours*: ComponentColourOptions
        ## hydrophone, vertical, inline and crossline (omitted fields stay). Saved opaque
    of ckMapLayer:
      mapLayer*: MapLayerKey
        ## the layer: its kind, file and role; `MarksKey` for the filters' marks
      shown*: bool ## drawn, or hidden; true for the marks
      mapScale*: float32
        ## the size scale of the layer's items, 0.25 to 8, or of the marks, 0.25 to 3
        ## (1: automatic); 0 leaves it
    of ckSelectPoints, ckHoverPoints, ckShowPoints:
      points*: seq[PointRef]
        ## ckSelectPoints: the points; ckHoverPoints: those under the
        ## pointer (none: off every point); ckShowPoints: those on the spot
        ## clicked, whose traces' record the main panel shows
      pointMode*: SelectMode
        ## ckSelectPoints: replace, add, toggle or remove, their traces
        ## likewise; or a range, from the point clicked last along its line
        ## to the first of `points`
      shotPath*: string
        ## ckShowPoints: of the listed files that hold a source's shot, the
        ## one to show it from; "" the first (the latest, `ShotIndex.points`)
      zoomMap*: bool
        ## ckSelectPoints: the map also centres on the points and zooms to a few station
        ## spacings round them (never farther out than it is)
      jump*: bool
        ## ckSelectPoints: the main panel also shows the record of the traces selected,
        ## as ckShowPoints does (a click on a source of a receiver gather)
    of ckSelectShotRows:
      shotRows*: seq[int] ## rows of the shot table (in time order); none: nothing chosen
      shotTraces*: bool
        ## also select the traces of the file shown that belong to those shots (the
        ## rule of the Shot log window's follow), and show the first
    of ckJoin:
      joinFile*: SessionId
        ## the open file the survey is matched to; none: the map only
      joinFiles*: seq[JoinFile] ## SPS and SEG P1 files. A CSV entry refuses the request.
      joinOptions*: JoinOptions
        ## the join's options: line names, components, the headers' coordinates
      joinUnits*: JoinUnits ## the units the user confirmed
      overwrite*: bool ## Replace the project's entire held survey instead of merging.
    of ckSelectUnmatched:
      unmatchedOf*: SessionId
        ## the joined file
    of ckChooseUnit:
      unitChoice*: UnitChoice
        ## the survey (its files) or the seismic file, and its unit by hand
        ## or back to what the headers say
    of ckChooseCrs:
      crsChoice*: CrsChoice
        ## the survey file (its path) and its system's code, or back to what its headers say
    of ckSurveyDraft:
      draftFile*: JoinFile ## The path and whole SPS reading, absent when removing the row.
    of ckSurveyUnits:
      unitsOf*: seq[JoinFile]
        ## survey files whose headers are read (from their first bytes, on a
        ## job each) for their coordinates' unit, cached by path. A CSV entry refuses the request.
    of ckInspect:
      inspect*: set[InspectPart]
        ## the parts of the Headers window on screen, which its reader reads
        ## (off the UI thread) until they change: the SEG-D record's headers
        ## of the record the plot shows (File headers), the header fields or
        ## the samples of the traces its Trace tab is about (the selection,
        ## else the trace under the pointer), the trace table's rows; none
        ## when the window is hidden. Changes nothing else: what was read is
        ## in `state`'s `headers`
      table*: TableView
        ## the trace table's columns, scope, order, Find, rows on screen and
        ## graph, while it is on screen
    of ckSpectrum, ckSpectrumDisplay, ckCloseSpectrum, ckSpectrumPanel, ckAuxWindow,
        ckSpectrumCursor,
        ckStepTrace:
      spectrum*: int
        ## ckSpectrumDisplay, ckCloseSpectrum, ckSpectrumCursor, ckStepTrace:
        ## the window (0 the live panel; FFT windows from 1, as `state`'s
        ## `spectra` lists them); ckStepTrace: an FFT window of one trace
        ## steps from its trace and shows the new one, one of a selection
        ## from the selection; a frozen one keeps its trace and steps the
        ## plot's selection; 0 steps the plot's selection
      spectrumOf*: PanelId
        ## ckSpectrum, ckStepTrace: the panel whose file, view and filters it
        ## is of (1: the Seismic window)
      stepBy*: int
        ## ckStepTrace: 1 the next trace of the record in the order shown,
        ## -1 the previous one (traces the trace filter hides are skipped,
        ## killed ones shown are not)
      cursor*: PlotCursor
        ## ckSpectrumCursor: `held` true holds the cursor at bin `x`'s
        ## frequency (`state`'s spectra give `binHz`) and on curve `y` as
        ## drawn (0 the first in the legend), which it then keeps when the
        ## bins or the curves drawn change; false lets it go to the pointer
      spectrumTraces*: seq[int]
        ## ckSpectrum: survey-wide ids of traces of the panel's file; none:
        ## the selected ones the panel shows, else the traces selected last
      spectrumShow*: SpectrumDisplay
        ## ckSpectrum, ckSpectrumDisplay: dB or linear, the frequency axis
        ## logarithmic, the whole trace or the plot's visible time, the raw
        ## and processed curves drawn
      frozen*: bool
        ## ckSpectrumDisplay: the window keeps the traces and the file it
        ## shows; off, it follows the plot again
      onScreen*: bool
        ## ckAuxWindow: the Aux window is open; ckSpectrumPanel: the live panel is on screen (it follows the
        ## Seismic window's view or selection, off the UI thread, only then)
    of ckOpenPlot, ckPlotDisplay, ckPlotCursor, ckClosePlot:
      plot*: int
        ## ckPlotDisplay, ckPlotCursor, ckClosePlot: the window (from 1, as
        ## `state`'s `plots` lists them)
      plotView*: AnalysisView
        ## ckOpenPlot: the analysis view, such as a spectrogram, cross-correlation
        ## or Envelope (instantaneous frequency and, with a reference, phase).
      plotOf*: PanelId
        ## ckOpenPlot: the panel whose file and filters it is of (1: the
        ## Seismic window)
      plotTraces*: seq[int]
        ## ckOpenPlot takes survey-wide trace ids of the panel's file. With none given,
        ## it uses the selection in the record shown, then a hover in that record.
        ## Spectrogram, envelope and cross-correlation take only the selection their panel
        ## shows, in plot order, and try the traces selected last if neither source applies;
        ## a spectrogram then takes the first shown trace neither killed nor dead.
        ## Node orientation takes the panel's traces regardless of selection.
      plotParams*: AnalysisParams
        ## ckOpenPlot, ckPlotDisplay: its settings (frame length and overlap,
        ## the phase's dB threshold, the lags, ...). A cross-correlation uses
        ## the reference chosen with ckSelectReference, and no other; an old
        ## `reference` field here is ignored
      plotFrozen*: bool ## ckPlotDisplay: it keeps what it shows
      plotCursor*: PlotCursor ## ckPlotCursor: where its cursor is held
      plotCursorOn*: int
        ## ckPlotCursor: the plot of the window it is held in (a curve view's:
        ## 0 the top one), whose x and curve `plotCursor` counts
    of ckNewProject, ckOpenProject:
      projectPath*: string
        ## ckOpenProject: the project folder, or the project.nif in it;
        ## ckNewProject: the folder to make, whose name is the project's
      projectName*: string
        ## ckNewProject: the project's name; "" for the folder's
      dataFolders*: seq[string]
        ## ckNewProject: its data folders; none: the folder the file list lists
      useSurvey*: bool
        ## ckNewProject: accepted for compatibility. After a restart the new project has no survey.
      bringMemory*: bool
        ## ckNewProject: accepted, and brings nothing, true or false. A project's records start
        ## empty. Records made with the project open in an earlier version are in the program's
        ## own database and are not shown in the project (they are shown with no project open).
        ## Edits made with no project are not brought into a new project.
      takePresets*: bool
        ## ckNewProject: the display presets are copied into it
    of ckProjectFolder:
      folderAction*: FolderAction ## add, remove, or locate (found at `folderPath`)
      folderPath*: string
        ## the folder added or removed (a removal takes the path the project stores for
        ## it too, as it stands), or where a missing one is now
      folderWas*: string ## locate: the missing folder, as the project names it
    of ckProjectCrs:
      crsCode*: string
        ## ckProjectCrs: the system's code ("EPSG:2278"); "" takes the project's system away
    of ckCloseProject, ckUpdateSurvey, ckImportAgain, ckClearSurvey, ckClearShotLog,
        ckListReferences, ckReloadVendors, ckBackupDatabase, ckRunMissing, ckRunQuality:
      discard
    of ckImportDatabase:
      confirmed*: bool
        ## the person confirmed the replacement; an agent is asked instead, and this is ignored
    of ckVendorMap:
      vendorMap*: string
        ## ckVendorMap: "automatic", "none", or the name of a loaded map (a map named
        ## so cannot be chosen: its name is the rule)
    of ckStoreReference:
      refStore*: StoredReference
        ## ckStoreReference: the trace (a survey-wide id), the window in ms
        ## (the trace as the file has it, turned over when it is reversed on its own,
        ## nothing else the plot decides; `phaseDeg` 180 turns it over after the cut)
        ## (`toMs` below 0: the trace's end) and the name
    of ckGenerateReference:
      refGenerate*: GeneratedReference
        ## ckGenerateReference: the sweep (frequencies, length, sample interval,
        ## tapers and their shape and parameter, type, amplitude, phase in
        ## degrees). `dtMs` 0: the file on show. `name` "": one made from the
        ## parameters. `taperShape` left out: cosine squared. `taperParam`
        ## left out or null: the shape's default. `phaseDeg` left out: 0;
        ## 180 degrees reverses the polarity. There is no separate polarity.
        ## `filter` left out: none (the sweep as it is). Else `kind`
        ## "linear phase" (`taps`, `highCutHz`, `highSlopeDb`, `lowCutHz`,
        ## `lowSlopeDb`) or "minimum phase" (`coefficients`, the filter's
        ## taps; or `family` "Butterworth" or "Chebyshev" with `highOrder`,
        ## `lowOrder`, the cutoffs and, for Chebyshev, `rippleDb`); a cutoff
        ## of 0 is off. `shiftSamples`: the bulk delay to back out, in whole
        ## samples, used when `shiftTyped` is true (else linear phase uses
        ## (taps - 1) / 2, and a minimum-phase filter none). Nothing is read from a file's headers
    of ckPilotReference, ckPilotPreview:
      refFromRecord*: PilotRule
        ## ckPilotReference, ckPilotPreview: `aux` true: auxiliary trace `trace`
        ## of the record, else trace `trace` of the record (from 1); the window
        ## from `startMs` for `spanMs`; `phaseDeg` 0 (left out) or 180 (turned
        ## over after the cut); `name` "": one made from the rule
    of ckSelectReference, ckDeleteReference, ckRenameReference,
        ckViewReference, ckCloseRefView:
      refId*: string
        ## ckSelectReference, ckDeleteReference, ckRenameReference,
        ## ckViewReference: the reference's id; "" for ckSelectReference is none
        ## (a correlation draws nothing; a vibrator signature uses the recorded reference, or the aux reference)
      refNewName*: string
        ## ckRenameReference: the new name
      refWindow*: int
        ## ckCloseRefView: the window
    of ckSetCompare, ckClearCompare, ckSwapCompare, ckCompareDisplay, ckCompareWindow:
      compareSlot*: CompareWhich
        ## ckSetCompare, ckClearCompare: A, B, or both (clear)
      compareTrace*: int
        ## ckSetCompare: a survey-wide trace id; -1 when compareRef is set
      compareRef*: string
        ## ckSetCompare: a reference's id; "" for a trace of an open file
      compareShow*: CompareOptions
        ## ckCompareDisplay: the window's alignment and what it draws
      compareOpen*: bool
        ## ckCompareWindow: true opens the window, false closes it
    of ckSubfolders:
      subfolders*: bool ## true: the subfolders' files are listed too
    of ckReportOptions:
      reportWindow*: ReportWindow ## required window: "missing" or "quality"
      reportOptions*: ReportOptions ## folder, subfolders and untold (omitted fields stay)
    of ckTreatAs:
      treatPath*: string ## the file
      treatKind*: string
        ## "shot", "continuous" or "sliced" forces the kind of recording; "automatic" takes the
        ## force off; "" leaves it as it is
      treatGrouping*: string
        ## "none", "flag" or "component" forces the grouping of the traces; "automatic"; ""
      treatSubSort*: string ## "station" or "time" forces the sort inside it; "automatic"; ""
    of ckStationMove:
      moveLine*: float64 ## ckStationMove: the receiver station's line (rounded to 1/100)
      movePoint*: float64 ## ckStationMove: its point (rounded to 1/100)
      moveIndex*: int ## ckStationMove: its point index (0: any index of that line and point)
      moveX*: float64 ## ckStationMove: the position the station sits at, in the survey's units
      moveY*: float64 ## ckStationMove: its Y
      moveElev*: float64 ## ckStationMove: its elevation, when `moveHasElev`
      moveHasElev*: bool ## ckStationMove: the move gives an elevation
      moveFrom*: float64
        ## ckStationMove: the shot time (`shotTime`, UTC POSIX seconds) the position holds from,
        ## when `moveHasFrom`
      moveHasFrom*: bool ## ckStationMove: the move holds from `moveFrom` on, else for every trace
      moveWasX*: float64
        ## ckStationMove: the X the station had, when `moveHasWas`, for the message that says
        ## how far it moved
      moveWasY*: float64 ## ckStationMove: the Y it had, when `moveHasWas`
      moveHasWas*: bool ## ckStationMove: `moveWasX` and `moveWasY` are given
      moveNote*: string ## ckStationMove: why the station was moved
      moveForget*: bool
        ## ckStationMove: take away the move of this station (at `moveFrom` when `moveHasFrom`,
        ## else the undated one); the position fields are then not used
    of ckTraceRule:
      ruleLine*: float64 ## ckTraceRule: the receiver station's line (rounded to 1/100)
      rulePoint*: float64 ## ckTraceRule: its point (rounded to 1/100)
      ruleIndex*: int ## ckTraceRule: its point index (0 to 32767)
      ruleComponent*: int ## ckTraceRule: the component (0 to 255) the rule holds for, only it
      ruleKind*: RuleKind ## ckTraceRule: `reversed`, `killed`, `excluded` or `filter`
      ruleOn*: bool
        ## ckTraceRule: the edit holds from `ruleFrom` on (true), or ends there (false: it
        ## ends an earlier rule of this kind from that time on)
      ruleAlways*: bool
        ## ckTraceRule: the rule holds in all records, with no start (`ruleFrom` is then not
        ## used or checked); a dated entry of the same kind later still overrides it
      ruleFrom*: float64
        ## ckTraceRule: the shot time (UTC POSIX seconds) the rule starts at: the shown
        ## record's time zero (`shotTime`); a rule that is not `ruleAlways` has one
      ruleProcessing*: Processing
        ## ckTraceRule, kind `filter`: the filters (`raw` and `aux` are not used)
      rulePlace*: FilterPlace
        ## ckTraceRule, kind `filter`: after the plot's filters, or instead of them
      ruleForget*: bool
        ## ckTraceRule: take away the entry of this station, component, kind and `ruleFrom`
        ## (with `ruleAlways`: the always entry; `ruleOn` and the filter are then not used)
    of ckTraceRulesAction:
      rulesAction*: TraceRulesAction ## The operation requested by the Trace rules window.
      rulesKeys*: seq[RuleKey] ## Distinct displayed keys for a group edit.
      rulesRevision*: int
        ## ckTraceRulesAction, a group edit: the revision of the trace rules when the
        ## selection was made. Undo and redo do not use it.
    of ckSensor:
      sensorComponent*: int = -1
        ## ckSensor: the component (`componentOf`: 2 vertical geophone, 1 hydrophone, ...) whose
        ## sensor this is, 0 to 255; 0: the traces that name no component. It must be given
      sensorValue*: float64
        ## ckSensor: the sensitivity as wired, in `sensorUnit`: finite, above 0, within 1e-12
        ## and 1e12 volts per SI unit. Left out (0, with no unit): it stays as it is
      sensorUnit*: string
        ## ckSensor: "V/(m/s)", "V/(in/s)", "V/(m/s²)", "V/g", "V/bar", "V/Pa" or "µV/Pa"
      sensorNaturalHz*: float64 = NaN
        ## ckSensor: the geophone's natural frequency in Hz, above 0 and at most 1000. Left
        ## out: it stays as it is
      sensorDamping*: float64 = NaN
        ## ckSensor: the geophone's damping as wired, a fraction of critical (0.70 for 70 %),
        ## above 0 and at most 2. Left out: it stays as it is
      sensorClearValue*: bool ## ckSensor: take the sensitivity away
      sensorClearNaturalHz*: bool ## ckSensor: take the natural frequency away
      sensorClearDamping*: bool ## ckSensor: take the damping away
      sensorForget*: bool ## ckSensor: take away the row of this component; the figures are then not used
    of ckReceiverGather:
      gatherLine*: float64 ## ckReceiverGather: the receiver station's line
      gatherPoint*: float64 ## ckReceiverGather: its point (its index never splits the station)
      gatherComponent*: int
        ## ckReceiverGather: the component number of the asked trace (0: it states none; -1:
        ## every component at the station). Traces of a known kind of sensor are taken by
        ## their kind alone (`gatherKind`); others by this number, in the asked trace's format
      gatherKind*: ComponentKind
        ## ckReceiverGather: the kind of sensor asked for: "hydrophone", "vertical", "inline"
        ## or "crossline" ("other", the default: not known). Traces of another known kind are
        ## never taken. An ask that names no trace (`gatherFamily` not given) needs it, or -1
      gatherFamily*: SensorFamily
        ## ckReceiverGather: the format of the asked trace's file, "SEG-Y", "SEG-D" or "other"
        ## (the trace menu gives it); "not given" (the default) for an ask that names no
        ## trace: then only traces of the kind `gatherKind` names are taken
    of ckCmpGather:
      cmpInline*: int ## ckCmpGather: the required inline bin number as labelled on the fold map
      cmpCrossline*: int ## ckCmpGather: the required crossline bin number as labelled on the fold map
      cmpComponent*: int = -1 ## ckCmpGather: -1 for all components, or 0 to 255 with a sensor
      cmpKind*: ComponentKind ## ckCmpGather: the sensor kind (hydrophone, vertical, inline or crossline)
      cmpFamily*: SensorFamily
        ## ckCmpGather: the source trace's format when known by the window. Omit for a sensor by kind.
    of ckOwnPosition:
      ownTrace*: int
        ## ckOwnPosition: the survey-wide id of the trace whose own header position is read
    of ckFileAuxMark, ckProjectAuxMark:
      auxFile*: string ## ckFileAuxMark: the open file whose mark it is
      auxPosition*: int
        ## the auxiliary trace's position, from 1, counted among a record's auxiliary traces in
        ## file order: the mark holds for that position in every record
      auxMarked*: AuxMarkState
        ## "yes": marked for correlation; "no": explicitly not marked (a file's, over the
        ## project's mark); "forget": no entry (a project's takes only "yes" and "forget")
      auxShiftMs*: float64
        ## the shift before correlating, in milliseconds, positive later; 0 for none
    of ckVibProfile:
      vibProfile*: VibQcProfile
        ## the settings to keep as the project's vibrator QC profile
    of ckVibWeights:
      vibWeights*: VibJobWeights
        ## the hold-down, baseplate and reaction-mass weights, kilograms; NaN is not set
    of ckQcLimits:
      qcSetAmplitude*: bool ## ckQcLimits: store `qcAmplitude` (its window is not kept)
      qcAmplitude*: AmplitudeParams
        ## ckQcLimits: the amplitude limits to keep as the project's, when `qcSetAmplitude`
      qcSetNoise*: bool ## ckQcLimits: store the fields named in `qcNoiseFields`
      qcNoise*: NoiseSettings
        ## ckQcLimits: the noise settings to keep as the project's, when `qcSetNoise`
      qcNoiseFields*: set[NoiseKept] = {NoiseKept.low .. NoiseKept.high}
        ## ckQcLimits: the noise fields to store. Defaults to the whole group.
      qcSetTolerance*: bool ## ckQcLimits: store `qcPositionTolerance` (0: the built-in default)
      qcPositionTolerance*: float64
        ## ckQcLimits: the position tolerance to keep as the project's, in the length unit
        ## of the coordinates, when `qcSetTolerance`; 0 returns to the built-in default
      qcClearAmplitude*: bool
        ## ckQcLimits: give the project's amplitude limits back to the program
      qcClearNoise*: bool
        ## ckQcLimits: give the project's noisy-trace area back to the program
      qcClearTolerance*: bool
        ## ckQcLimits: give the project's header position tolerance back to the program
      qcSetSnr*: bool ## ckQcLimits: store `qcMinSnrDb`
      qcMinSnrDb*: float64 = NaN ## ckQcLimits: the finite minimum SNR (dB) when `qcSetSnr`
      qcClearSnr*: bool ## ckQcLimits: clear the minimum SNR
    of ckImportShotLog, ckEditShotCell, ckUndoShotEdit, ckRedoShotEdit:
      logPath*: string ## ckImportShotLog: the file to read
      logMap*: ShotLogMap ## ckImportShotLog when logMapped, or with logAcceptMap
      logMapped*: bool ## ckImportShotLog: a map was given (else the last map, or a guess)
      logShowMap*: bool
        ## ckImportShotLog: stage the file and show its column map before any plan or write
      logAcceptMap*: bool
        ## ckImportShotLog: accept the staged map `logReview` names, carried in `logMap`
      logDropMap*: bool
        ## ckImportShotLog: discard the staged import `logReview` names; nothing is written
      logReview*: int
        ## ckImportShotLog: which staged map the accept or the drop answers
      logAnswer*: Option[ShotImportAnswer]
        ## ckImportShotLog: the import's own answer to the question about shots of the
        ## table the file lacks: remove or keep (not cancel). None, the default, asks the
        ## user and waits
      logRow*: int
        ## ckEditShotCell: the row of the shot table (in time order), when `logTime` is
        ## not given
      logTime*: Option[int64]
        ## ckEditShotCell: the time of the shot (UTC microseconds since 1970). When
        ## given, the shot table's shot with this time is edited, whatever `logRow`
        ## says, and nothing is written when the table has no such shot
      logCol*: int ## ckEditShotCell: the shot table's column (its catalogue order)
      logCell*: string ## ckEditShotCell: the new cell text
    of ckAnswerShotImport:
      shotAsked*: int ## the question answered (`shotImportAsked`); another one is ignored
      shotAnswer*: ShotImportAnswer
    of ckAddLeap, ckRemoveLeap, ckReloadLeaps, ckResetLeaps:
      leapYear*: int ## ckAddLeap: the year
      leapMonth*: int ## ckAddLeap: the month
      leapStep*: int ## ckAddLeap: +1 or -1
    of ckCutGather:
      cutOptions*: CutOptions
        ## the record's length and start, the alignment, the format, the order of its traces
      cutDest*: string ## the file to write: a new name, in a folder that exists
    of ckUnderlay:
      underlayDo*: UnderlayActionKind
        ## ckUnderlay: what to do: add, remove, show, opacity, moveUp, moveDown, system,
        ## clearSystem or find
      underlayFile*: string
        ## ckUnderlay: the underlay: for add, the absolute path of its file; for the others, the
        ## absolute path it was added with
      underlayFound*: string
        ## ckUnderlay, find: the absolute path of the file found in place of the one that moved
      underlayCode*: string
        ## ckUnderlay, add and system: the coordinate system's code ("EPSG:32614") the
        ## underlay is in; "" for add takes the system the file states
      underlayShown*: bool ## ckUnderlay, show: whether the underlay is shown
      underlayOpacity*: float64 ## ckUnderlay, opacity: 0 (clear) to 1 (solid)
    of ckExportShotSps:
      spsOptions*: ShotSpsOptions ## the revision, defaults, point code and time
      spsDest*: string ## the file to write: a new name, in a folder that exists
    of ckNamePattern:
      patternAction*: NamePatternAction
        ## ckNamePattern: save (add, or replace the one with the same label,
        ## case ignored), delete by label, or choose by label
      namePattern*: OutputPattern
        ## ckNamePattern: the pattern to save; for delete and choose, `name`
        ## is the label (empty chooses today's naming). A part of kind `npVendor` takes
        ## a vendor map's field by name, written in the part's `text`
    of ckOutputText:
      textAction*: OutputTextAction
        ## ckOutputText: save (add, or replace the one with the same name,
        ## case ignored), delete by name, or choose by name
      textTemplate*: OutputText
        ## ckOutputText: the template to save; for delete and choose, `name`
        ## is the name (empty: Output writes the viewSEG default text header, a slice by
        ## shot log writes its own). A line may hold
        ## `{vendor:NAME}`, a vendor map's field by name
    of ckOutputBinary:
      binaryAction*: OutputBinaryAction
        ## ckOutputBinary: save (add, or replace the one with the same name,
        ## case ignored), delete by name, or choose by name
      binarySet*: OutputBinary
        ## ckOutputBinary: the set to save; for delete and choose, `name` is
        ## the name (empty chooses no binary header value)
    of ckWindows:
      window*: WindowId
        ## ckWindows: which window
      windowPatch*: WindowPatch
        ## ckWindows: the settings that window keeps
    of ckAddJobCounts, ckClearJobCounts:
      jobConfirmed*: bool
        ## ckAddJobCounts, ckClearJobCounts: the person confirmed it; an agent is asked instead, and this is ignored
      jobConsumer*: int
        ## ckAddJobCounts: which ready preview to capture; 0 is any, otherwise the reader's ord plus one
      jobSetKind*: bool
        ## ckClearJobCounts: also set the project's gather kind in that clear
      jobKind*: string
        ## ckClearJobCounts: the gather kind to set, "shot" or "receiver"
    of ckJobSwitches:
      jobReceivers*: string
        ## ckJobSwitches: "append", "overwrite" or "default"; "" leaves that side
      jobSources*: string
        ## ckJobSwitches: as `jobReceivers`, for the sources
    of ckAgentLevel:
      agentLevel*: AgentLevel
        ## the level agent control runs at from now on
    of ckRunVibratorQc:
      vibFolder*: string ## required: the folder whose signature files are judged
      vibSubfolders*: bool ## its subfolders' files too

  CommandOrigin* = enum
    ## Where a command came from: what normally decides whether its changes
    ## are saved (`keeps`). Keep-level `ckMapFilters`, `ckMapOptions`, `ckFollowLatest`,
    ## `ckReportOptions`,
    ## `ckNoiseOptions`, `ckHeadersOptions`, `ckShotLogOptions` and
    ## `ckComponentColours` are saved like window changes, and an agent's trace edits, file
    ## auxiliary marks and Treat as are kept from level keep up.
    coWindow = "a window"
      ## the user, in a window: saved as before
    coAgent = "agent control"
      ## an agent (`remote/tools`): usually for the session only. Keep-level `ckMapFilters`,
      ## `ckMapOptions`, `ckFollowLatest`, `ckReportOptions`, `ckNoiseOptions`, `ckHeadersOptions`,
      ## `ckShotLogOptions` and `ckComponentColours` are saved like window changes.
