## The application state, and the only two ways it changes:
##
## - `apply(state, command)`: a user intent, issued by the UI;
## - `drainInbox(state)`, once per frame: what the workers posted and the
##   jobs that finished.
##
## Both run on the UI thread, which owns the state; `initAppState` marks the
## thread that calls it as the UI thread. The UI reads the state through the
## accessors below, which do not let it change anything.
##
## **Trace panels.** A panel that shows a file has a reader thread
## (`core/reader`). Showing a gather holds the file (`Jobs.hold`) and hands
## it to the reader, which posts the panel's layout; the view then fits the
## whole gather. The UI reports what its plot shows (`ckView`); when the
## request sent last does not cover that view (`covers`), a new one is made
## (`requestFor`) and the panel's `requestGen` goes up. A tile is taken in
## only when it answers the newest request: older ones are dropped. The
## newest `MaxTiles` tiles of each panel are kept, so a view keeps showing
## what it has (the previous tile, the coarser one) until the new tile comes.
##
## **Views.** The frontend moves a panel's view with the `core/zoom` forms
## and reports each new one (`ckView`); a view reported past the data is
## kept inside it (`core/zoom`'s limits). A view that starts a gesture (a
## drag, a box zoom, a burst of wheel turns, a typed scale, a fit) is sent
## with `remember`, and the one it replaces is kept for "back" (`ckBack`).
## When `core` sets a view itself (back, or the whole gather once it is laid
## out) it bumps the panel's `jumps`, and the frontend follows.
##
## **Order.** `ckSort` gives layer 0 an order (keys, or the file's order):
## the panel's reader sorts, off this thread, and the view stays where it
## is. The plot goes on drawing the tiles in the old order until the first
## tile in the new one comes (`sorting` says so meanwhile), then drops them.
##
## A command that does not fit the state (a file that is no longer open, a
## gather out of range) changes nothing and says why in the log, as a
## warning: the UI may issue a command in the same frame as the change that
## made it stale, and that must not crash anything. A hover is the
## exception: it comes with every move of the mouse, so a hover on a trace
## no open file has clears the hover and says nothing.
##
## **Highlighting, linked.** The trace under the plot's pointer (`ckHover`)
## and the selected traces (`ckSelect`, `ckClearSelection`) are survey-wide
## trace ids in the `Selection`, so the plot and the map show the same
## ones. A hovered trace comes with the points it was recorded at
## (`hoverAt`: from its keys as a tile carries them, so that a loaded
## relation file fills the stations its headers lack), which the map lights
## up; the points under the map's pointer (`ckHoverPoints`) come with the
## traces recorded there (`hoverTraces`), which the plot draws as it draws
## its own hover. `ckShowPoints` shows the record of a source's traces;
## `ckSelectPoints` selects points and their traces, or the stations along
## a line from the point clicked last (a range). When the hover lights
## nothing up in the other view, `hoverNote` says why. None of it reads a
## trace or makes a layer again: both are found again only when the survey
## changes (`relink`).
##
## **Settings.** The settings (`core/settings`) change only through
## commands: `ckSettings`, and the plot's display, order and display header,
## which a new plot window then starts with; opening a file adds it to the
## recent files. Given a folder (`keepSettingsIn`), they are saved there by
## the disk thread a moment after they last changed (`SaveDelay`, `persist`)
## and at `shutdown`; `ckExportSettings` and `ckImportSettings` write and
## read a file of the user's, and `ckResetSettings` goes back to the
## defaults, keeping a copy.
##
## **What is saved, and who changed it.** Every command says where it came
## from (`Command.origin`): a window, or agent control. A change from
## either changes what the program shows and uses, but only the user's own
## reaches what is saved for the next run (`keeps`): the state holds the
## settings in effect (`settings`) and those as the user left them by hand
## (`keptSettings`, what is saved), and every change of the settings goes
## through one template (`change`) that makes it on the second only when
## `keeps` says so. What a command starts and a job finishes (an open's
## recent file, a listing's recent folder, an import) carries its
## command's origin until then. The window arrangement an agent reports is
## not saved either. What an agent does is still written to the log.
##
## **Edits to traces.** Killing a trace and reversing its polarity
## (`ckEdit`) change lists kept per file (`core/edits`), by the trace's
## index in the file, never the file: they hold for the session, through
## another record, a sort, a gain change, and a step to another file and
## back (the file is opened again under a new id, the lists are its path's).
## Each change has the panels that show the file make their view's tiles
## again (the reader does it from the samples it holds when it can); the
## tiles from before are drawn until then. A kill, or a restore, also has
## the next tile set the panel's level again, as the level leaves killed
## traces out.
##
## **The survey** (`core/survey`): where sources and receivers are, for the
## map. Each open file's positions are read from its keys by a job once it
## is open (`surveyjobs.positionsWork`), and leave with the file. Survey
## files (SPS, SEG P1) are loaded on their own (`ckLoadSurvey`): a file
## named to File > Open, dropped, given on the command line or clicked in
## the file list that is a survey file goes there instead of the plot (the
## open job tells by its first bytes, `surveyjobs.openFileWork`).
##
## **No undo history.** Each change to the edits is its own inverse, so
## `ckUndoEdit` reverts a file's last one and `ckClearEdits` takes every
## edit away (and is undone the same way); header edits are a patch, undone
## by removing an entry; views have "back". None of these needs a general
## history of commands. A window's edit of the station moves, the trace rules
## or the plot roles is the exception (`undoKeptEdit`): it is undone in what
## is in effect and in what a save writes. Undoing one that changed only an
## entry an agent added for this run puts that entry back in what is in effect
## and does not write it.

import std/[algorithm, hashes, math, monotimes, options, os, sequtils, sets, strutils, tables, times]
from std/unicode import runeSubStr, cmpRunesIgnoreCase
import parseSEG
from processSEG/core/types import sameInterval
from processSEG/core/workspace import Workspace, initWorkspace
from processSEG/qc/amplitude import AmplitudeParams
from processSEG/pipeline import Pipeline, items, initPipeline
from cutfile import readProblem
from processing import changesSamples, ownShownWords, reverseShownWords
from editmarks import shiftNote
from shotfollow import ShotQuery, ShotMatch
import pathlist, signatures, sweeppairs, nif
import agentlevels, analysis, analysisreader, breaknorm, closer, compare, comparejobs, components,
  correlatejobs,
  coordreport, crsdef, crsjobs, crsrows,
  correlateread, cutgather, cutgatherjobs, diskio,
  edits, filejobs,
  filelist, filememory, filesystem, firstbreakjobs, firstbreaks, identity, inbox, inspector, jobs,
      join, layouts, leapfile, log,
  mapstate, memoryjobs, panels, persist, pick, project, projectjobs, projectnif, qclimits,
    receivergather,
    outputbinary, outputnames, outputtext, reader,
  recordingkind, recordqc, referencejobs, references, selection, session, settings,
      shotfollowtarget, shotlayout, shotlog, shotsort,
  ofile, jobsurvey, shotlogjobs, shotlogstore, shotlogsps, shotselect, shotselectjobs, shotspsjobs,
  shots, spectra,
  spectrumreader, spread, stationindex, stationmoves, stationzoom, survey, surveycrs, surveyjobs,
      threads,
      tiles, traceids, tracerules,
      vendorfieldjobs,
  traceorder, treatas, underlays, underlaystate, underlaywork, vendorfieldlist, vendorjobs,
  vendormaps, vibjudge, vibprofile, watch, windowbook, zoom
import records/[queries, schema, storeprotocol, storethread, travelnames]
from writeest import sizeWords

export agentlevels, analysis, compare, edits, filelist, filememory, firstbreaks, identity, inbox,
    jobs, join,
    shotfollowtarget, shotselect,
    layouts, log, windowbook,
  mapstate, panels, persist, pick, project, outputnames, recordqc, references, selection, session,
    settings,
  shots, spectra, spread, survey, threads, tiles, traceids, underlays, underlaystate,
  vendorfieldlist, vendormaps, zoom
export CutOptions, CutOrder, CutStandard, initCutOptions
export InspectPart, ChosenBy, Chosen, Inspection, MaxInspected, MaxInspectedValues, MaxTableRows
export tracetable
export WatchInterval
export StoreState, ContentId, RecordsAccess

const
  MainPanel* = PanelId(1)
    ## The panel `initAppState` makes; opened files appear in it.
  MaxTiles* = 4          ## tiles kept per panel, newest last
  FloatValues* = 32_768  ## values in view the Float gain takes its level from, at most
  MaxNotices* = 20       ## notices kept
  MaxOwnPositions = 32
    ## traces whose own header position is kept (`askOwnPosition`), at most
  MaxOwnHeaderBytes* = 16 * 1024 * 1024
    ## the bytes of the records' own header positions kept (`ownHeaders`: 32 a trace), at most
  MaxTraceReads* = 16
    ## traces read for agent control and not taken, kept at most
  MaxPanelValues* = 48 * 1024 * 1024
    ## the values (192 MiB, and as much on the GPU) a panel's tiles hold at
    ## most: the oldest are dropped first, the newest is always kept
  SlowPer64* = 30.0
    ## ms a read waits for 64 traces' samples, at least, on a slow drive: the
    ## panel then reads further ahead (`SlowReadAhead`), in larger reads
  SlowChunkTraces* = 256 ## traces per read from a slow drive (else the reader's 64)
  MaxPrepareBytes* = 2'i64 * 1024 * 1024 * 1024
    ## a file larger than this (2 GiB) is not prepared: its index and keys
    ## would hold too much memory beside the file shown

type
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
      ## use the template named; an empty name is the writer's own text

  OutputBinaryAction* = enum
    ## What an output-binary command does.
    obaSave = "save"
      ## add the set, or replace the one with the same name, case ignored
    obaDelete = "delete"
      ## forget the set named
    obaChoose = "choose"
      ## use the set named; an empty name sets no binary header value

type
  CommandKind* = enum
    ckOpen = "open"                      ## open files (one interactive job each) and keep them open
    ckBrowse = "browse"                  ## list files and folders in the file list
    ckShowFile = "show file"             ## show a file in a panel, in place of the one it shows
    ckShowTrace = "show trace"           ## show a trace of a file (a message names it), selected
    ckClose = "close"                    ## close an open file
    ckCancelJob = "cancel job"           ## stop a running job, or one that waits
    ckReorderJob = "reorder job"         ## move a waiting job in its lane's queue
    ckRemoveJob = "remove job"           ## take a waiting or finished job off the list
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
    ckHover = "hover"                    ## the trace under the cursor
    ckSelect = "select"                  ## change the selected traces
    ckClearSelection = "clear selection" ## no trace selected
    ckLoadSurvey = "load survey"         ## read SPS or P1 files into the survey
    ckUnloadSurvey = "unload survey"     ## take a survey file's layer out of the survey
    ckMapView = "map view"               ## what the map shows (zoom, pan, size)
    ckMapBack = "map back"               ## the map's view before the last gesture
    ckMapLayer = "map layer"             ## show or hide a layer of the map
    ckSelectPoints = "select points"     ## change the points selected on the map, and their traces
    ckHoverPoints = "hover points"       ## the points under the map's pointer, and their traces
    ckShowPoints = "show points' record" ## show the record of the traces recorded at map points
    ckSelectShotRows = "select shot log rows"
      ## choose rows of a loaded shot log: their points on the map are selected, and with
      ## `shotTraces` the traces of the file shown that belong to those shots, the first shown
    ckJoin = "join geometry" ## import a survey: on the map, matched to a file's traces
    ckSelectUnmatched = "select unmatched"
      ## select the traces a join left unmatched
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
      ## name, or choose one (an empty name is the writer's own text)
    ckOutputBinary = "output binary"
      ## save a SEG-Y binary header set into the project, delete one by its
      ## name, or choose one (an empty name sets no binary header value)
    ckTheme = "theme" ## the theme the program is drawn in, as View > Theme picks it
    ckNewProject = "new project"
      ## make a project folder (Project > New project) and open it: the session's files stay open
    ckOpenProject = "open project"
      ## open a project (its folder, or the project.nif in it): the files open and the survey
      ## on the map are closed, and the project's opened
    ckCloseProject = "close project"
      ## close the project open: back to working without one (its files and survey closed)
    ckBackupDatabase = "backup database"
      ## copy the open project's records database into the project folder as records.vsdb
    ckImportDatabase = "import database"
      ## replace the open project's local records database with the folder's copy
    ckProjectFolder = "project folder"
      ## add or remove a data folder of the project open, or say where a missing one is now
    ckProjectCrs = "project crs"
      ## the project's coordinate system, by its code, or taken away (a code of ""): kept in the
      ## project; for this run only when none is open; a read-only project is not changed. A
      ## projected or latitude/longitude system of the Earth only
    ckClearSurvey = "clear survey"
      ## take the imported survey away: the open files' traces have their own
      ## coordinates again, the map its survey files out, the project (if open)
      ## no survey; an import under way is cancelled. No file is changed
    ckUpdateSurvey = "update survey"
      ## copy the project's survey files again from the originals that changed, and read them
    ckReopen = "reopen"
      ## open a file again with other options (its standard, its headers all checked,
      ## two's-complement mantissas, mapped or not), in the panels that show it
    ckVendorMap = "vendor map"
      ## the project's vendor map: a map's name, "automatic" or "none" (a project must be open)
    ckReloadVendors = "reload vendor maps"
      ## read the vendor header maps again (the project's, the user's, the program's, the
      ## environment's): files open show the new decode
    ckListReferences = "list references"
      ## read the reference archive in force (and the main one, when a project is open)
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
    ckCopyReference = "copy reference"
      ## copy a reference of the main archive into the project open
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
      ## them back to what is told from the file; remembered for the file
    ckFileAuxMark = "file aux mark"
      ## mark an auxiliary trace position of a file for correlation (with its shift), make it
      ## explicitly not marked, or forget the mark; remembered with the file's edits
    ckProjectAuxMark = "project aux mark"
      ## mark an auxiliary trace position for correlation in every file of the project (with
      ## its shift), or forget the mark; kept in the project
    ckSubfolders = "subfolders"
      ## the file list includes the subfolders' files, or not; the folder is listed again
    ckVibProfile = "vibrator profile"
      ## keep these settings as the project's vibrator QC profile
    ckQcLimits = "qc limits"
      ## keep these amplitude limits, this noise exclusion, or this header-position
      ## tolerance in the project, or give a named group back to the program. A part
      ## not named is left as stored. Giving a group back drops its fields, as if
      ## never set
    ckVibWeights = "vibrator weights"
      ## keep these as the project's vibrator QC job weights
    ckStationMove = "station move"
      ## say that a receiver station sits at another position (from a time on), or take that
      ## move away; kept in the project, never written into a survey or seismic file
    ckTraceRule = "trace rule"
      ## say that a receiver's component is reversed, killed, excluded from the plot's
      ## filters or filtered from a record on, or take such a rule away; kept in the project,
      ## never written into a seismic file
    ckSensor = "sensor"
      ## type the sensitivity of the sensor of one component (as wired, in the unit it was
      ## typed in), or take that row away; kept in the project, for the amplitude readout in
      ## physical units
    ckOwnPosition = "own position"
      ## read the position a trace's own header gives its receiver, as the file has it on disk,
      ## off the UI thread, for the station move's choice; changes nothing
    ckReceiverGather = "receiver gather"
      ## collect one receiver station's trace from every listed seismic file into one record
      ## held in memory, for looking at; read-only, nothing is written, on a job
    ckImportShotLog = "import shot log"
      ## read a shot log and keep it; stored in the project when one is open and writable
    ckRemoveShotLog = "remove shot log"
      ## drop a loaded shot log; a writable project also drops its copy
    ckClearShotLog = "clear shot log"
      ## drop every shot log (loaded or being read) and the project's copies of them; the
      ## log files the user imported are not touched
    ckRemapShotLog = "remap shot log"
      ## parse a loaded shot log again with another map, on a job
    ckEditShotCell = "edit shot log cell"
      ## overlay one cell of a loaded shot log; a writable project writes the copy
    ckUndoShotEdit = "undo shot log edit"
      ## put back the text a cell of a loaded shot log had before the last edit
    ckShotLayout = "shot log layout"
      ## keep how a loaded shot log's grid is laid out (its columns' order, widths and
      ## visibility, and its sort); a writable project stores it with the log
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
      ## slice the continuous recording the Seismic window shows into one record per shot of a
      ## loaded shot log, and write them to a new file, on a job
    ckExportShotSps = "export SPS"
      ## write the shots of a loaded shot log, with its edits, as an SPS file of source points,
      ## on a job; an existing file is never replaced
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
      ## stays. A map layer's scale outside 0.25 to 8, one that is not a number, a layer
      ## given twice or a list over 64 is refused in words and nothing of that command is
      ## taken. A file outside the project is not written
    ckAgentLevel = "agent level"
      ## set how far agent control may go: look, change, keep or write. Only a window
      ## gives it; an agent cannot raise or lower the level

  Command* = object
    ## A user intent: the only way the UI changes the state.
    origin*: CommandOrigin
      ## where it came from: a window unless agent control says so
    case kind*: CommandKind
    of ckOpen, ckBrowse, ckLoadSurvey:
      paths*: seq[string]
        ## relative or absolute: one file opens once, however it is named
      showFirst*: bool                ## ckBrowse: show the first file found in the main panel
      quiet*: bool
        ## ckBrowse: a folder that is not there (any more) is said quietly, not
        ## as an error (the folder listed last, listed again at start)
    of ckClose: file*: SessionId
      ## the open file's id
    of ckCancelJob, ckRemoveJob: job*: JobId
      ## the job's id
    of ckReorderJob:
      reordered*: JobId ## the job's id
      position*: int ## 0 runs next
    of ckGather, ckView, ckDisplay, ckHeader, ckSort, ckReverseAll, ckBack, ckShowFile,
        ckShowTrace, ckEdit, ckUndoEdit, ckRedoEdit, ckClearEdits, ckExportEdits, ckImportEdits,
        ckFilter, ckRetry, ckStopReading, ckPrepare, ckProcessing, ckDisplayPreset, ckOwnFilter,
        ckTimeShift, ckOpenPair, ckCorrelate:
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
    of ckHover: trace*: int ## survey-wide trace id; -1 for none
    of ckSelect:
      traces*: seq[int] ## survey-wide trace ids
      mode*: SelectMode ## how they change the selection
      all*: bool
        ## true: `traces` is every trace the Seismic window shows (the Seismic / Aux choice
        ## and the hidden killed traces applied), whatever `traces` says (Edit > Select all)
    of ckClearSelection, ckResetSettings, ckFileMemory: discard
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
      slogIndex*: int ## which loaded shot log
      slogLayout*: ShotLayout ## how its grid shows it
    of ckLayout: arrangement*: string ## the toolkit's layout text
    of ckSaveLayout: layoutName*: string
      ## the name to keep it under
    of ckTheme: theme*: string
      ## the theme file's name, as View > Theme lists them (`tokyo-night`,
      ## without `.toml`); "" follows the system (Everforest Dark or Light)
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
    of ckMapLayer:
      mapLayer*: MapLayerKey ## the layer: its kind, file and role
      shown*: bool ## drawn, or hidden
      mapScale*: float32
        ## the size scale of the layer's items, 0.25 to 8 (1: automatic size); 0 leaves it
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
      shotLogId*: int ## the loaded log's id
      shotRows*: seq[int] ## its data rows; none: nothing chosen
      shotTraces*: bool
        ## also select the traces of the file shown that belong to those shots (the
        ## rule of the Shot log window's follow), and show the first
    of ckJoin:
      joinFile*: SessionId
        ## the open file the survey is matched to; none: the map only
      joinFiles*: seq[JoinFile] ## SPS, SEG P1 files and CSV tables
      joinOptions*: JoinOptions
        ## the join's options: line names, components, the headers' coordinates
      joinUnits*: JoinUnits ## the units the user confirmed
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
    of ckSurveyUnits:
      unitsOf*: seq[JoinFile]
        ## survey files whose headers are read (from their first bytes, on a
        ## job each) for what they say of their coordinates' unit; a file
        ## read once is not read again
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
        ## its selected traces there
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
        ## ckOpenPlot: what it shows: a spectrogram, the envelope and
        ## instantaneous phase, the phase spectrum, a cross-correlation
      plotOf*: PanelId
        ## ckOpenPlot: the panel whose file and filters it is of (1: the
        ## Seismic window)
      plotTraces*: seq[int]
        ## ckOpenPlot: survey-wide ids of traces of the panel's file; none:
        ## its selected traces there, else the trace under the pointer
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
        ## ckNewProject: the survey files on the map now are imported into it
      bringMemory*: bool
        ## ckNewProject: accepted, and brings nothing, true or false. A project's records start
        ## empty. Records made with the project open in an earlier version are in the program's
        ## own database and are not shown in the project (they are shown with no project open).
        ## Edits made with no project are not brought into a new project.
      takePresets*: bool
        ## ckNewProject: the display presets are copied into it
    of ckProjectFolder:
      folderAction*: FolderAction ## add, remove, or locate (found at `folderPath`)
      folderPath*: string ## the folder added or removed, or where a missing one is now
      folderWas*: string ## locate: the missing folder, as the project names it
    of ckProjectCrs:
      crsCode*: string
        ## ckProjectCrs: the system's code ("EPSG:2278"); "" takes the project's system away
    of ckCloseProject, ckUpdateSurvey, ckClearSurvey, ckClearShotLog, ckListReferences,
        ckReloadVendors, ckBackupDatabase:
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
    of ckSelectReference, ckDeleteReference, ckRenameReference, ckCopyReference,
        ckViewReference, ckCloseRefView:
      refId*: string
        ## ckSelectReference, ckDeleteReference, ckRenameReference, ckCopyReference,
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
        ## ckStationMove: the trace time (UTC POSIX seconds) from which the position holds,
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
        ## ckTraceRule: the trace time (UTC POSIX seconds) the rule starts at: the shown
        ## record's start; a rule that is not `ruleAlways` has one
      ruleProcessing*: Processing
        ## ckTraceRule, kind `filter`: the filters (`raw` and `aux` are not used)
      rulePlace*: FilterPlace
        ## ckTraceRule, kind `filter`: after the plot's filters, or instead of them
      ruleForget*: bool
        ## ckTraceRule: take away the entry of this station, component, kind and `ruleFrom`
        ## (with `ruleAlways`: the always entry; `ruleOn` and the filter are then not used)
    of ckSensor:
      sensorComponent*: int
        ## ckSensor: the component (`componentOf`: 2 vertical geophone, 1 hydrophone, ...) whose
        ## sensor this is, 1 to 255
      sensorValue*: float64
        ## ckSensor: the sensitivity as wired, in `sensorUnit`: finite, above 0, within 1e-12
        ## and 1e12 volts per SI unit
      sensorUnit*: string
        ## ckSensor: "V/(m/s)", "V/(in/s)", "V/(m/s²)", "V/g", "V/bar", "V/Pa" or "µV/Pa"
      sensorForget*: bool ## ckSensor: take away the row of this component; the value is then not used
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
      qcSetNoise*: bool ## ckQcLimits: store `qcNoise` in place of the settings' noise
      qcNoise*: NoiseSettings
        ## ckQcLimits: the noise settings to keep as the project's, when `qcSetNoise`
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
    of ckImportShotLog, ckRemoveShotLog, ckRemapShotLog, ckEditShotCell,
        ckUndoShotEdit, ckRedoShotEdit:
      logPath*: string ## ckImportShotLog: the file to read
      logMap*: ShotLogMap ## ckImportShotLog when logMapped; ckRemapShotLog: the new map
      logMapped*: bool ## ckImportShotLog: a map was given (else the last map, or a guess)
      logIndex*: int ## which loaded shot log
      logRow*: int ## ckEditShotCell: the data row
      logCol*: int ## ckEditShotCell: the column
      logCell*: string ## ckEditShotCell: the new cell text
    of ckAddLeap, ckRemoveLeap, ckReloadLeaps, ckResetLeaps:
      leapYear*: int ## ckAddLeap: the year
      leapMonth*: int ## ckAddLeap: the month
      leapStep*: int ## ckAddLeap: +1 or -1
    of ckCutGather:
      cutLog*: int ## the loaded shot log whose shots are cut (its index)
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
      spsLog*: int ## the loaded shot log to write (its index)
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
        ## is the name (empty chooses the writer's own text). A line may hold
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
    of ckAgentLevel:
      agentLevel*: AgentLevel
        ## the level agent control runs at from now on

  CommandOrigin* = enum
    ## Where a command came from: what decides whether its changes are
    ## saved (`keeps`).
    coWindow = "a window"
      ## the user, in a window: saved as before
    coAgent = "agent control"
      ## an agent (`remote/tools`): for the session only

  Notice* = object
    ## A brief notice: a background job ended (the frontend shows it for a
    ## moment; the log keeps it).
    severity*: Severity
    text*: string
    serial*: int ## counts up from 0, never reused

  WaitKind* = enum
    ## What does not answer (`waiting`, `listingWait`).
    wkNone = "none"
    wkOpening = "opening"       ## the open of the file a panel is to show
    wkReading = "reading"       ## a panel's read of the file it shows
    wkUnreadable = "unreadable" ## the file a panel shows cannot be read now (its drive went away)
    wkListing = "listing"       ## the listing of the folder
    wkWatching = "watching"     ## a look at the folder listed
    wkHeaders = "headers"
      ## the Headers window's read of a file's headers or samples

  Waiting* = object
    ## Something the user waits for that the drive does not answer: what the
    ## plot and the Files window say, with Cancel and Retry.
    kind*: WaitKind
    path*: string ## the file or the folder
    silent*: Duration ## how long it has not answered (on `fs.now`)
    job*: JobId = NoJob ## the job Cancel stops (an open, a listing); `NoJob` for none
    why*: string ## wkUnreadable: why, in plain words
    cause*: UnreadCause ## wkUnreadable: a drive that fails, a file cut short, or a stop

  Pending = object
    ## An open or close job the state waits for.
    job: JobId = NoJob
    path: string
    session: Session  ## a closing file's session, kept until its close job ends
    panel: PanelId    ## an open: the panel it is shown in (`ckShowFile`); NoPanel: the main one
    gather: int       ## an open: the gather shown first (a file opened again: the one it showed)
    unwanted: bool    ## an open no longer wanted (another file was chosen): dropped when it comes
    follow: bool      ## an open "Follow the latest" made: shown only when the file is whole
    quiet: bool       ## a close of a file the plot stepped away from: not logged
    by: CommandOrigin
      ## an open: who asked for it (the user's goes to the recent files kept)
    reopened: bool
      ## an open "Reopen with options" made: its file takes the place of the open
      ## one only when it opened with traces, else the file stays as it was
    tried: OpenChoice ## a reopen: the choice it asks for, written only once it is taken in
    replacesOpen: bool
      ## a reopen of a file that was open: the new session is dropped when
      ## that session is gone before it arrives (the file was closed)
    revived: bool
      ## the file was let go of to be shown again (it changed on disk) while
      ## this reopen was still reading: the new session is shown all the same
    swapped: bool ## a reopen: its file took the place of the open one (its job ends quietly)
    hold: bool
      ## an open made so a correlation can run again: not shown; the derived view stays

  Carry = object
    ## What a file that is opened again keeps, taken from the open file when
    ## the new one takes its place: its selection, geometry join and the
    ## analysis windows of its traces.
    oldBase, count: int ## the old file's first survey-wide id, and its traces
    selected: seq[int] ## the selected traces (indices in the file)
    joined: bool
    join: Joined
    plots, spectra: seq[int] ## the ids of the windows of its traces

  Reopen = object
    ## A panel that showed a file another program changed: it shows the
    ## file again once the file stops changing.
    path: string
    panel: PanelId
    gather: int
    held: bool ## the derived view stays; the file is opened and correlated, not shown raw

  SurveyHolds = ref object
    ## The geometries jobs read in place (the project's survey a batch write joins from, the
    ## relation records and the survey a window's scan reads), kept alive for each job.
    ## A ref so the windows, which hold the state read-only, can add to it.
    held: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## per running job
    left: seq[tuple[job: JobId; geometry: ref SurveyGeometry]]
      ## those of jobs abandoned while their work still ran, until it is back
    pins: seq[tuple[job: JobId; pin: RootRef]]
      ## the other objects jobs fill or read through their addresses (a window's sink, its
      ## note), per running job (`holdRef`)
    pinsLeft: seq[tuple[job: JobId; pin: RootRef]]
      ## those of jobs abandoned while their work still ran, until it is back
    joined: RootRef
      ## what the trace quality scans join, made from the survey files `joinedFrom` (`keepJoin`):
      ## the next scan of the same survey is given it again
    joinedFrom: seq[int] ## the ids of the survey files' layers it was made from, in order

  CorrelateHold = ref object
    ## One correlation, kept until its job has ended. A ref, not shared memory:
    ## `result.opened` is a `Session`, and a `Session` in shared memory is not traced.
    job: JobId = NoJob
    result: CorrelateResult
    origin: string ## the file on disk
    refId: string ## the reference it was made from
    gen: uint64 ## `correlateGen` when it was submitted; a newer one drops this result

  Loading = object
    ## A survey file being loaded, or an open file's positions being read.
    job: JobId = NoJob
    path: string
    session: SessionId ## positions: the open file; `NoSession` for a survey file
    order: int         ## the serial of the ask (`loadSerial`)

  Linked = tuple[survey, selection, loading: int; active: GatherRef]
    ## what the hover's links and note were found from

  JoinStep* = enum
    ## What a join is doing.
    jpReading = "reading the survey files" ## and working out what joining them does
    jpJoining = "matching"                 ## the readers stopped, the keys changed

  Joining = object
    ## The survey import under way (Project > Import survey): one at a time.
    job: JobId = NoJob           ## the job of its step; `NoJob`: none under way
    step: JoinStep
    session: SessionId
      ## the file matched to; `NoSession`: the map only
    loads: seq[JobId]
      ## its files' loads onto the map, until their layers come
    added: seq[SurveyLayerId]
      ## the layers they gave (taken out again at a cancel)
    orders: seq[tuple[path: string; order: int]]
      ## when each file its read makes a layer of was asked (`loadSerial`); guards two
      ## interactive jobs running at once (not reachable while that lane runs one at a time)
    replaced: seq[tuple[by: SurveyLayerId; layers: seq[SurveyLayer]]]
      ## the layers of the same files they took the place of (put back at a
      ## cancel or a failure)
    checkLater: bool
      ## a relation file loaded meanwhile: the file's records are checked
      ## once, when the match ends (against the survey imported, or that file)
    waits: bool
      ## the match is over (or none): the end waits for `loads`
    outcome: JoinOutcome
      ## how the match ended
    words: seq[string]
      ## what it did, in plain words
    path, name: string
    files: seq[JoinFile]
    options: JoinOptions
    units: JoinUnits
    geometry: ref SurveyGeometry ## once read: kept alive while the join reads it
    relations: ref SurveyGeometry
      ## its relation records, when kept apart from `geometry`
      ## (`SharedRelations`): a relation file's map layer's; nil for none
    reused: seq[ref SurveyGeometry]
      ## the loaded layers' relations its read uses where they are: kept
      ## alive until it ends
    plan: JoinPlan
    survey: JoinSurvey
    joined: bool ## the join's job said it was done (`mkJoined`)
    revision: int ## the file's keys' revision after the join (`mkJoined`)
    movesTouched: bool ## the join's moves changed a receiver field
    movesCount: int ## traces whose receiver fields those moves changed
    held: int = -1 ## the holds on the file its job found: none (-1: it never ran)
    paused: seq[PanelId] ## the panels whose readers let go of the file for it
    auto: bool ## a file opened in a project, matched to its survey without the window
    carried: bool
      ## a file opened again: the match is said to start then, and kept or
      ## dropped only once it ends
    by: CommandOrigin ## who asked for the import (the user's is kept in the project)
    cleared: bool
      ## Clear survey came while it ran: it is cancelled, and whatever its job
      ## still does is undone (its end never records a join)

  AutoOPlan = object
    ## The O file to make from an import's X records (or a project's), and where.
    sources: seq[string]                ## the X files' paths
    names: seq[string]                  ## and their names
    geometries: seq[ref SurveyGeometry] ## their relations
    options: JoinOptions                ## the line names the made file is read with
    staging: string                     ## the file made, in the project's folder; "" when none is made
    why: string                         ## why none is made
    projectDir: string                  ## the project that was open
    previous: string                    ## the O file of the survey this one replaces; "" for none
    identity: string                    ## the X files as they were read (`xIdentity`)

  Joined* = object
    ## An open file joined with survey files: what it was joined with and how.
    session*: SessionId
    files*: seq[JoinFile]
    options*: JoinOptions
    units*: JoinUnits
    plan*: JoinPlan              ## what the join did, trace by trace counted
    survey*: JoinSurvey          ## what the survey files gave
    words*: seq[string]          ## `plan` in plain words
    geometry: ref SurveyGeometry ## the stations it was joined with
    relations: ref SurveyGeometry
      ## the relation records it was joined with, when apart from `geometry`
      ## (a relation file's map layer's); what its records are checked against

  SurveyRestore* = enum
    ## Where a project's survey stands.
    srNone = "none"       ## none imported
    srLoading = "loading" ## being made from `survey.bin`
    srLoaded = "loaded"   ## on the map, and every file opened is matched to it
    srKeeping = "keeping" ## being copied into the project, `survey.bin` written
    srFailed = "failed"   ## could not be made (`ProjectState.surveyNote` says why)

  ProjectState* = object
    ## The project open (`core/project`): none while `dir` is "".
    dir*: string                    ## the project folder
    doc*: ProjectDoc                ## its document as this run has it
    readOnly*: bool                 ## another program has it open, or it is of a newer version: nothing is written
    whyReadOnly*: string
    owner*: Owner                   ## who holds its lock, when this program does not
    folders*: seq[PlaceLook]        ## where each data folder was found
    originals*: seq[OriginalLook]   ## each survey file's original against its copy
    unused: seq[string] ## the copies of survey files of the document no layer uses (dropped at the next save)
    offer*: bool ## originals changed since they were copied: "Update from the original" is offered
    survey*: SurveyRestore
    surveyNote*: string             ## why the survey failed
    restoreMs*: float64             ## how long its survey took to be made from `survey.bin` last
    revision*: int                  ## bumped on every change
    lock: FileLock
    job: JobId = NoJob              ## the open (or the making) of a project under way; `NoJob` for none
    jobDir: string
    jobBy: CommandOrigin
    useSurvey: bool                 ## the project being made takes the session's survey once open
    surveyJob: JobId = NoJob        ## its survey's job (made, kept, updated)
    lookJob: JobId = NoJob
    originalsJob: JobId = NoJob     ## the look at its survey originals (a job of their own)
    geometry: ref SurveyGeometry    ## its survey, as the joins read it; nil until made
    joinSurvey: JoinSurvey
    queue: seq[SessionId]           ## files opened, to be matched to its survey
    rebuilding: bool                ## survey.bin was rejected and is being made again from the copies
    layersAfterKeep: bool           ## the copy under way began at the open: the map's layers follow it
    docRev, savedRev: int
    refusedRev: int                 ## the revision whose document was too large to save, said once
    changedAt: MonoTime
    userArrangement: string         ## the user's own window arrangement, back when the project closes
    userWindows: WindowBook         ## the user's live window book, back when the project closes
    userKeptWindows: WindowBook     ## the book a save writes, back when the project closes
    userLayoutOnDisk: bool          ## the user's layout file was known to exist when it opened
    userPresets: seq[DisplayPreset] ## the presets in effect before it opened, back when it closes
    userProcessing: Processing      ## the plot's filters in effect before it opened, back when it closes
    userBreakModel: BreakModel      ## the first-break model in effect before it opened, back when it closes
    by: CommandOrigin               ## who opened it

  JoinOutcome* = enum
    joNone = "none"
    joJoined = "joined"           ## its keys hold the survey's values now
    joNothing = "nothing matched" ## no trace matched: nothing changed
    joCancelled = "cancelled"     ## nothing changed
    joFailed = "failed"           ## nothing changed
    joMapOnly = "on the map"
      ## no file was open: the survey is on the map, no trace matched

  JoinReport* = object
    ## How the last join ended, for the dialog.
    serial*: int        ## goes up with each join that ends
    session*: SessionId
    name*: string       ## the file's name
    outcome*: JoinOutcome
    words*: seq[string] ## what it did, or why not, in plain words
    unmatched*: int     ## the traces it left unmatched
    heldAtJoin*: int = -1
      ## the holds on the file (readers) its keys were changed with: always
      ## none; -1 when they were not changed

  Asked = object
    ## What the Headers window's reader was asked for last.
    parts: set[InspectPart]
    traces: seq[int]
      ## survey-wide ids
    edits: seq[set[TraceEdit]]
      ## theirs, when shown as displayed
    own: seq[OwnFilter]
      ## each trace's own filter, when shown as displayed; the default for none
    hasOwn: seq[bool]
    shiftMs: seq[float64] ## each trace's time shift, when shown as displayed; 0 for none
    displayed: bool
    shown: SessionId
      ## the file the plot shows, when traces are shown as displayed (only
      ## its traces are read so); NoSession otherwise
    record: (SessionId, int)
      ## a SEG-D record: its file and index; (NoSession, -1) for none
    vendor: (SessionId, int)
      ## the file whose vendor blocks the File headers tab shows, and its SEG-D
      ## record (-1 for another standard); (NoSession, -1) for none
    vendorGen: int ## the maps' load it was asked with
    flow: (bool, string, GatherKind)
      ## the plot's polarity, its pipeline's steps (`stepsText`), the
      ## gather's kind
    display: DisplaySettings
      ## the plot's display, compared by `sameProcessing`
    around: int
      ## the plot's windows around the first break (`AroundCache.sig`); 0 for none
    joins: int
      ## the geometry joins ended so far (`joinReport.serial`): a join
      ## changes the keys the Trace tab shows (read here, never the file's
      ## `keysRevision`, which a join's job writes)
    positions: int
      ## the record checks' revision (`RecordQc.revision`) while the trace table shows the
      ## position error, which they find; 0 otherwise
    keysRev: seq[int]
      ## the shown files' keys revisions (`Session.keysRevision`), in the
      ## order of the traces asked for, then the table's file if it is
      ## another: a station move changes those keys. Not the file's own
      ## `keysRevision` (a join's or a move's job writes it)
    table: TableView ## the trace table's, when on screen
    tableOf: (SessionId, Slice[int])
      ## the trace table's file and the traces it has rows for; NoSession for none

  LiveKey = object
    ## What the live spectrum panel was asked for: a new request when it
    ## changes.
    session: SessionId
    traces: seq[int]
    window: (float64, float64)
    processing: Processing
    killed: seq[int]
    own: string ## the own filters of `traces` (`ownKeyOf`)

  VendorState* = object
    ## The vendor header maps (`core/vendormaps`).
    folders: seq[VendorFolder]
      ## the program's, the user's and the environment's, as the frontend gave them
    load: VendorLoad        ## the newest load taken in
    asked: int              ## loads asked for; a load older than the last asked is dropped
    gen: int                ## the load taken in: what a decode of a file was made with
    job: JobId = NoJob
    saidNone: bool          ## "no maps" was said, and no map has been found since
    choice: VendorChoice    ## the project's rule for the maps; automatic outside a project
    loud: bool              ## the load asked for last was the user's (Reload vendor maps): said always
    lastSaid: string        ## what the last load said: a load that says the same is quiet
    mismatched: seq[string] ## the files the project's map was said not to apply to

  RecordState* = enum
    ## Where an opened file stands in what is remembered about files (the records database,
    ## `core/records`).
    rsReading ## its first and last bytes and its modification time are being read
    rsLookingUp ## the records database is looking up its stamp
    rsChecking
      ## contents of its size and first and last 64 KiB are remembered, none proven its own
      ## by its stamp: the hash of every byte decides, and its edits wait
    rsNew ## no content remembered is its own
    rsConfirmed ## its content is a remembered one (`Remembered.content`)
    rsSession
      ## nothing is remembered in this run, or the records database cannot be reached: its
      ## edits are for this session only

  Remembered = object
    ## An opened file's place in what is remembered (`RecordState`).
    path: string
    state: RecordState
    identity: FileIdentity      ## its quick identity once read; its full hash once taken
    modified: Time              ## its modification time as it was identified
    size: int64                 ## its size as the session opened it
    openModified: Time          ## its modification time as the session opened it
    content: ContentId          ## its content (`rsConfirmed`); `NoContent` for none
    job: JobId = NoJob          ## the identification under way; `NoJob` for none
    hashJob: JobId = NoJob      ## the hash of every byte under way; `NoJob` for none
    lookup: RequestId           ## a lookup asked again (the job's timed out); `NoRequest` for none
    candidates: seq[ContentRow] ## `rsChecking`: the contents its hash is compared with
    making: RequestId           ## the content being made for it; `NoRequest` for none
    hashWhy: string             ## `rsChecking`: why its hash could not be taken; "" for none
    offers: seq[Offer]          ## what its lookup offered, said once it is decided
    verifying: bool
      ## opened again at the size and time its record was decided on: its first and last
      ## bytes are read again (`identify`), its edits waiting meanwhile
    lookupAt: MonoTime ## when `lookup` was asked
    opened: Time ## when it was opened

  Bound = object
    ## A content of the records database that files open this run are bound to.
    revision: int64    ## its edits row's revision as last known (0: no row)
    base: EditLists    ## what that row holds, as last known: the base of a merge
    writing: RequestId ## the edits write in flight (one at a time); `NoRequest` for none
    sent: EditLists    ## what it writes
    sentRev: int       ## the `keptRevision` it was made from
    savedRev: int      ## the `keptRevision` the row holds; -1: to be written
    remade: bool       ## it was made again once after it was gone (`ewGone`)
    failSaid: bool     ## a failed write of it was said (until one is written)
    goneSaid: bool     ## that another program removed it was said
    extra: string      ## what a later version wrote in its row, written back as it was read
    unreadable: bool
      ## its row has lists this version cannot read: it is never written over, and the
      ## files of it keep their edits for the session
    joining: bool ## being joined into another content of the same hash (`joinInto`)

  RecWriteKind = enum
    rwEdits   ## an edits write (`Bound.writing`)
    rwMake    ## a content made for a file (`Remembered.making`)
    rwRemake  ## a content made again after it was gone
    rwTreat   ## the parts of a choice
    rwOther   ## sightings, touches, full hashes, removals
    rwChanged ## the contents another program changed, read again
    rwJoin    ## two contents of one hash joined (`joinInto`)

  RecWrite = object
    ## What a request handed to the store thread was for (`takeRecords`).
    kind: RecWriteKind
    content: ContentId
    path: string
    other: ContentId ## `rwJoin`: the content joined into
    sent: EditLists  ## `rwMake`, `rwRemake`: the edits written with the content
    sentRev: int     ## ... the `keptRevision` they were taken at

  MemoryList* = object
    ## What the File memory window lists: every file the store remembers.
    records*: seq[FileRecord] ## the newest opened first
    problems*: seq[string]    ## documents that could not be read
    listing*: bool            ## a listing is under way
    listed*: bool             ## a listing came
    revision*: int            ## bumped when it changes

  BreakView = object
    ## A record panel's first-break overlay as it shows it (`shownBreaks`): of the result with
    ## `key` at `revision`, with `model`, and whose picks those are.
    key: BreakKey
    revision: int
    model: BreakModel
    guided: GuideState
    why: string
    shown: FirstBreaks

  AroundCache = object
    ## What the scope "each trace, around the first break" asks the reader for, for one panel
    ## (`refreshAround`): made again only when the model, the record or the order changes.
    panel: PanelId
    sig: int
    built: int ## how many times it was made for the panel (tests: a pan makes none)
    entries: seq[WindowEntry]
    info: AroundInfo

  BreakFilterFind = object
    ## What the map's first-break filters (`BreakFilters`) show for the record shown: the
    ## overlay's flags of the result its panel shows, or would show with the overlay on.
    hits: BreakFilterHits
    made: tuple[on: set[MapFilter]; file: SessionId; gather, base: int; key: BreakKey;
      revision: int; model: BreakModel; guided: GuideState; state: BreakState; why: string]
      ## what `hits` were made of: made again only when it changes
    revision: int ## bumped when `hits` change

  ShotCellEdit = object
    ## One cell edit of a loaded shot log, for undo. Not saved with the project.
    row, col: int
    before, after: string

  LoadedShotLog = ref object
    ## A shot log read into this run. Its text is `log`'s, not a second copy.
    id: int
    name: string
    source: string          ## the file it was read from
    stored: string          ## the copy's file name under shotlogs/; "" when not stored
    map: ShotLogMap
    layout: ShotLayout      ## how the grid shows it; kept by column name
    layoutKept: ShotLayout  ## what a save writes, when `layoutSplit`
    layoutSplit: bool       ## the layout in effect is not what a save writes
    log: ShotLog
    view: ShotView
    revision: int           ## bumps when a job assigns a new view
    busy: bool              ## a job is reading it: a cell edit waits
    undo: seq[ShotCellEdit] ## cell edits that can be taken back; capped
    redo: seq[ShotCellEdit] ## edits undone, until a new edit clears them

  ShotLogJobKind = enum
    sjImport, sjLoad, sjSave, sjRemap, sjRebuild, sjDelete

  ShotLogWork = object
    job: JobId = NoJob
    kind: ShotLogJobKind
    id: int ## the loaded log, or -1 before an import has one
    sink: ShotLogSink
    name: string
    source: string
    stored: string
    map: ShotLogMap

  DerivedReceivers = object
    ## The O records derived from X records, for the check of receiver gathers against
    ## them where no O records are loaded: made once on a job. One entry for the survey's
    ## X file (`relationLayer`), which the Records window, the record shown and the map's
    ## template box all read; and one for each joined file's own geometry, from that
    ## alone. An entry is found by the identity of what it was derived from, and dropped
    ## when that is no longer the survey's X file (unloaded, another loaded first, an O
    ## file loaded) or the join's geometry is gone.
    entries: seq[DerivedEntry]
    runs: int ## jobs started

  DerivedEntry = object
    source: ref SurveyGeometry    ## the X records derived from (held: its identity)
    relations: ref SurveyGeometry ## the derived O records; nil while none are
    job: JobId = NoJob            ## the job deriving them
    failed: string
      ## why the job ended without them (cancelled, or its error); "" when it did not. Not
      ## derived again until the user asks (`retry` of `derivedFor`)

  SaveTrack = object
    ## A saved document (the settings, the layout, the project's file) as the disk thread
    ## reports its saves (`takeSaved`). A save counts as done once handed over; a failure
    ## takes that back, and the document is tried again `SaveRetry` after the failure.
    serial: int ## counts the handings; an outcome of an older one is ignored
    inFlight: bool ## the save handed over last (`serial`) has not reported yet
    failed: bool ## the last outcome was a failure, of revision `failedRev`
    failedRev: int
    retryAt: MonoTime ## not tried again before this, unless it changed meanwhile
    warned: bool ## a failure was seen since the last success: the recovery is said
    name: string ## the document in words, as the last save named it

  Overlay[T] = object
    ## A value in effect beside the document. When `on`, reads use `value`;
    ## a save still writes the document.
    on: bool
    value: T

  CatalogHold[T] = object
    ## A named list in effect, with the label chosen and the nodes a save
    ## writes back. Not a field of the document.
    items: seq[T]
    itemLater: seq[seq[NifNode]]
    restLater: seq[NifNode]
    chosen: string
    has: bool

  KeptFit* = enum
    ## What one application of an edit did to one copy.
    kfSame    ## the copy already was so
    kfApplied ## the copy changed
    kfAbsent  ## the entry the edit names is not in this copy

  EditKept* = object
    ## What applying an edit to the copy in effect, and again to the copy a
    ## save writes, did. The second is never a copy of the first.
    fit*: KeptFit
    stored*: bool
      ## the copy a save writes changed
    agentEntry*: bool
      ## that copy was not edited: the entry is only in effect

  KeptUndoKind = enum
    kuMoves, kuRules, kuRoles

  KeptStep = object
    ## One window edit of a list a save can write, so undo puts both copies back.
    agentEntry: bool
    touchedKept: bool
    case kind: KeptUndoKind
    of kuMoves:
      moveLive0, moveLive1: StationMoves
      moveKept0, moveKept1: StationMoves
      moveOn0, moveOn1: bool
    of kuRules:
      ruleLive0, ruleLive1: TraceRules
      ruleKept0, ruleKept1: TraceRules
      ruleOn0, ruleOn1: bool
    of kuRoles:
      roleLive0, roleLive1: seq[string]
      roleKept0, roleKept1: seq[string]
      roleInProject: bool

  AppState* = object
    ## Everything the views show. Move-only.
    log: MessageLog
    selection: Selection
    hoverNote: string                                     ## why the hover lights nothing up; "" when it does
    linked: Linked
    inspect: Inspection
      ## what the Headers window shows of the files' bytes
    chosenFrom: (int, int, bool)
      ## what `chosen` is of: the selection's revision of its selected
      ## traces, of its hover while none is selected (-1 while some are),
      ## and "Follow the pointer"
    asked: Asked
      ## what its reader was asked for last
    inspectGen: uint64
      ## the newest request's
    answerGen: uint64
      ## the newest answer's taken in
    survey: Survey ## the survey files loaded and the open files' positions
    map: MapState ## the map's view and hidden layers
    loading: seq[Loading] ## the jobs that fill the survey
    droppedLoads: seq[JobId]
      ## loads a cancelled import started: a layer one still posts is not taken
    loadSerial: int ## counts the survey files asked for (`Loading.order`)
    checking: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## the relations each record check reads in place, kept alive until it
      ## ends (destroyed after `jobs`, whose runners stop first)
    leftChecks: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## those of checks (and of the map's record checks, `qcHeld`) listed
      ## cancelled while their work still ran (abandoned, `Jobs.tend`): kept
      ## until the work is back (`Jobs.workingOn`)
    joining: Joining
      ## the join under way (its geometry, too, destroyed after `jobs`)
    moveBases: seq[tuple[session: SessionId; bases: seq[ReceiverBase]]]
      ## per open file, the receiver fields a station move replaced
    ownHeaders: seq[tuple[session: SessionId; traces: Slice[int]; own: OwnHeaders]]
      ## per record of an open file, its own header positions (`core/geometryqc`), read once
      ## while the file is open and the vendor maps unchanged; the newest last, at most
      ## `MaxOwnHeaderBytes` together
    moveQueue: seq[SessionId]
      ## open files waiting for a station-move job
    movesJob: JobId = NoJob
      ## the station-move job under way; `NoJob` for none
    movesPaused: seq[PanelId]
      ## the panels whose readers let go of the file for that job
    movesSession: SessionId
    movesRevision: int
    movesChanged: int
    movesDone: bool ## the job posted what it did (`mkMoves`)
    leapGen: int
      ## how many times the leap table has been adopted; only increases
    leapQueue: seq[SessionId]
      ## open files waiting for their times to be read again
    leapJob: JobId = NoJob
      ## the leap-second re-read under way; `NoJob` for none
    leapPaused: seq[PanelId]
      ## the panels whose readers let go of the file for that job
    leapSession: SessionId
    leapName: string
      ## the file the re-read is for, so a cancel can name it after it is closed
    leapRevision: int
    leapChanged: bool
    leapDone: bool ## the job posted what it did (`mkLeap`)
    cutJob: JobId = NoJob
      ## the slice by shot log under way; `NoJob` for none
    gatherJob: JobId = NoJob
      ## the receiver gather being collected; `NoJob` for none
    backupJob: JobId = NoJob
      ## the records-database backup under way; `NoJob` for none
    importJob: JobId = NoJob
      ## the records-database import under way; `NoJob` for none
    importHold: bool
      ## set before the import job is submitted, cleared when it finishes: edits are not
      ## written into the database about to be replaced
    importFolder: string
      ## the project folder captured when the import was asked
    importPath: string
      ## the local records file captured then
    importReopenOnClose: bool
      ## a close Import gave up will still finish: reopen this store when it does
    importReopenStore: StoreId
      ## the store that close belongs to
    folderCopyState: string
      ## the folder copy last looked at: "" not yet, "checking", "yes", "no", "silent"
    folderCopyAt, folderCopySize, localAt: string
      ## that look's date and size, and the local file's last change, in words
    folderCopySerial: int
      ## the look asked last; an older answer is dropped
    folderCopyPending: bool
      ## a look is on the disk thread and has not answered
    cutSink: CutSink
      ## what that job found, read once the job has ended
    cutOutcome: string
      ## the last cut's outcome line, for the dialog; "" before any
    cutPath: string
      ## the file the last slice wrote; "" when it wrote none
    spsJob: JobId = NoJob
      ## the SPS export under way; `NoJob` for none
    spsSink: SpsSink
      ## what that job found, read once the job has ended
    spsOutcome: string
      ## the last export's outcome line, for the shot log window; "" before any
    spsPath: string
      ## the file the last export wrote; "" when it wrote none
    spsLogId: int = -1
      ## the id of the shot log the last export was of; -1 before any
    oOutcome: string
      ## the last O file's outcome line; "" before any
    oPath: string
      ## the file the last one wrote; "" when it wrote none
    autoJob: JobId = NoJob
      ## the job that makes the O file of an import of X records alone; `NoJob` for none
    autoSink: AutoOSink
    autoPlan: AutoOPlan
      ## the import it follows: imported again with the O file once the job ends
    autoAwaits: string
      ## the made O file being loaded, to be kept in the project; "" when none
    madeWaits: string
      ## the made O file loaded while the project's survey job ran: kept once that job has
      ## ended; "" when none
    autoFor: seq[string]
      ## the X files the O file being loaded or waiting was made from
    oFailed: seq[string]
      ## the X files (`xIdentity`) whose O file could not be made this session: not made again
      ## by itself (an import tries again)
    remakeO: bool
      ## the project's X files were updated from their originals: the made O file is made
      ## again once its survey is read
    recJob: JobId = NoJob
      ## the job that describes the shown file as a recording for the cut dialog
    recSink: RecordingSink
    recPath: string ## the file `recJob` reads (its row of the file list takes the kind)
    recKey: tuple[session, revision, vendors: int]
      ## the file, its keys revision and the vendor maps' load `recFacts` (or the job) is for
    recFacts: RecordingFacts
    recHave: bool ## `recFacts` is the answer for `recKey`
    recWhy: string ## why `recFacts` is not `ready` when `recHave`: what the job said
    vfJob: JobId = NoJob
      ## the job that lists the vendor fields of one open file (`watchVendorFields`)
    vfKey: tuple[session: SessionId; vendors: int]
      ## the file and the vendor maps' load `vfJob` is for
    vfLists: seq[VendorFieldList]
      ## the fields of each shown file, as read for the maps' load now in force
    joins: seq[Joined]
      ## the open files joined with survey files
    project: ProjectState
      ## the project open, if any (`dir` "" for none)
    earlier: Table[string, seq[FileRecord]]
      ## per open file (by path): what is remembered about earlier outputs of
      ## its name, other files whose edits are not its own
    earlierSaid: HashSet[string]
      ## the keys of earlier outputs said in the log, once each
    joinReport: JoinReport
      ## how the last join ended
    heads: seq[SurveyHead]
      ## what survey files' headers say of their unit, as read for the
      ## import's window (`ckSurveyUnits`), by the path it named
    headJobs: seq[tuple[job: JobId; path: string]]
      ## the job reading each of `heads` that is not done
    catalog: CrsCatalog
      ## the coordinate systems the library lists, read once (`needCrsCatalog`)
    catalogJob: JobId = NoJob
    runCrs: Option[CrsDef]
      ## the coordinate system for this run: chosen with no project open, never kept, dropped
      ## when a project opens
    crsSerial: int
      ## the number of the last look-up asked for or voided (`ckProjectCrs`, `ckChooseCrs`)
    crsProjectAsk: int
      ## the look-up whose answer the project's (or the run's) system takes; another is stale
    crsFileAsks: Table[string, tuple[ask: int; store: bool; origin: CommandOrigin]]
      ## per survey file, the look-up whose answer its choice takes, whether that
      ## answer is kept on the file's survey copy (a window, or an agent who may keep),
      ## and who asked, so a late refusal uses their words
    underlays: seq[UnderlayRow]
      ## the pictures under the map, the top one first (`ckUnderlay`)
    underlayNext: int ## the number the next picture gets
    crsChoices: ImportCrs
      ## the systems the user chose by hand for survey files in the import's window
    crsChoiceStores: Table[string, bool]
      ## whether the session choice for that path was allowed to be kept when it was made
    unitChoices: ImportUnits
      ## the units the user chose by hand in the import's window
    spreads: Spreads
      ## relation records made for the map's planned spreads (`core/spread`)
    derived: DerivedReceivers
      ## the O records derived from the X records the records' check reads
    shots: ShotIndex
      ## the folder listed's shots, matched to the survey's sources (`core/shots`)
    recordQc: RecordQc
      ## what the map's filters find in the record shown (`core/recordqc`)
    breaks: seq[FirstBreaks]
      ## the first-break overlay's results, one per record and guide (the given model the
      ## picks were guided by) a panel with the overlay on shows (and the last few it
      ## showed), oldest first
    breaksReplaced: seq[JobId] ## jobs given up for a newer key: they end quietly
    breakRevisions: int ## the last `FirstBreaks.revision` given: each change gets a new one
    breakViews: seq[BreakView]
      ## each record panel's overlay as it shows it (`shownBreaks`), made when its result or
      ## its model changes rather than on every frame
    arounds: seq[AroundCache]
      ## the windows of the panels that normalise around the first break (`refreshAround`)
    breakFilters: BreakFilterFind
      ## the map's first-break filters on the record shown (`followBreakFilters`)
    batchSurvey: SurveyHolds
      ## the geometries each job given their addresses reads (`holdSurvey`, `holdGeometry`),
      ## until it ends
    qcHeld: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
      ## the relation records each filters' job reads in place, kept until it ends
    unitsWarned: string
    unitsSaid: HashSet[string] ## the units said to disagree, once a session
                                 ## the disagreement of the units the loaded files name said last
                                 ## (`unitsDisagree`); "" while they agree
    loadNamed: seq[string]
      ## the files the listing was asked for: loaded when it finds them survey files
    saidPositions: HashSet[string]
      ## files whose positions' problems were said; folders said to hold no coordinates
    panels: seq[Panel]
    auxOpen: bool ## the Aux window is open: its panel follows the Seismic window's record
    heldBack: seq[PanelId]
    auxOnNoted: seq[string] ## the first file whose all-auxiliary record switched Aux on: said once a session
                              ## panels that could not show their file: a job had it to itself
    sessions: seq[Session]
    opening, closing: seq[Pending]
    files: FileList ## the file list
    edits: Table[string, FileEdits]
      ## per file (by `keyOf` its path): the traces killed and reversed
    editKey: Table[string, string]
      ## a path opened this run of a file opened under another too (a copy,
      ## a link: the same bytes), to the path whose `edits` it shares
    editsMoved: int
      ## bumped when `edits` or `editKey` change other than through a file's own edits (an
      ## entry moved or dropped): with `shownChangesHere`, `editsRevision`
      ## (`linkSame`); a path not in it has its own
    noEdits: FileEdits ## always empty: `editsOf` for a file with none
    noEffective: EffectiveEdits ## always empty
    rulesRevision*: int ## bumped by every change of the project's trace rules
    effective: Table[int, EffectiveCache]
      ## per panel (by id), the effective edits of the gather it shows, made once for the
      ## same session, gather, keys, rules and edits (`effectiveFor`)
    showFound: PanelId ## show the first file the listing finds here; NoPanel for none
    jump: tuple[path: string; trace, record: int]
      ## a trace to show once its file is open (`ckShowTrace`); "" for none
    unmatched: HashSet[string]
      ## the file and the words of each warning a plot window gave of a trace that cannot be
      ## matched to its whole reference (`core/signalend`): said in Messages once each
    oldScans: seq[JobId] ## scans replaced by a newer listing: they end quietly
    quietScan: JobId = NoJob ## a listing of the folder listed last: a missing folder is said quietly
    kindJob: JobId = NoJob
      ## the job reading the kinds of the listed files (`startKinds`); one at a time
    kindCache: KindCache
      ## the kinds read this session: a folder listed again reads only the files without one
    treats: Table[string, TreatAs]
      ## what the user forced for a file (by its path) as the listing and the commands know it
    treatsKept: Table[string, TreatAs]
      ## the part of `treats` that is the user's own, which the store keeps: an agent's choice is
      ## for the session only and never reaches a document the edits are written to
    treatsPending: Table[string, TreatAs]
      ## what a listing found for a file in a document the file's hash has not confirmed (it
      ## may be another content's), without the parts a command set: shown beneath what the
      ## commands set (`shownTreat`), but no job uses it (`treatInForce`)
    treatsOwn: Table[string, set[TreatPart]]
      ## the parts of a file's choice that a command set this session (`treatsTouched`)
    treatsOwnKept: Table[string, set[TreatPart]]
      ## those of them that a command of the user's window set (`keeps`): only these override
      ## what the document says in `treatsKept`
    treatsTouched: HashSet[string]
      ## the paths a command changed this session: a late answer of the kinds job does not
      ## put back what it read before
    treatJobs: Table[string, JobId]
      ## by path, the job looking up which content keeps the user's choice (`treatWork`): one at
      ## a time for a file, and what it hands over is the choice as it is then
    treatParts: Table[string, set[TreatPart]]
      ## by path, the parts of the user's choice changed since they were last handed to the
      ## store thread: those it sets (a second viewSEG's other parts stay)
    unread: seq[tuple[panel: PanelId; cause: UnreadCause; why: string]]
      ## the panels whose file cannot be read now, and why (`mkUnread`)
    speeds: seq[tuple[panel: PanelId; ms: float64]]
      ## per panel: ms its reads wait for 64 traces, smoothed (`SlowPer64`)
    prepareWanted: string ## the file to prepare (`ckPrepare`); "" for none
    preparing: tuple[job: JobId; path: string] ## the prepare job running; `NoJob` for none
    prepared: tuple[job: JobId; session: Session]
      ## the file prepared, opened and unshown until the user steps to it
    prepareFailed: string ## the file whose preparing failed last: not tried again
    watch: FolderWatch
      ## looks at the listed folder and the open files; none until needed
    watchEvery: Duration ## the pause between its looks
    reopens: seq[Reopen] ## panels waiting for a changed file to stop changing
    openChoices: Table[string, OpenChoice]
      ## per file: the options "Reopen with options" gave it, used by every
      ## later open of it this run; a file not in it opens with the defaults
    sigChoices: array[2, SignatureChoice]
      ## "Use these for every .dat (.vib) file of this listing": the options a signature file of
      ## that kind opens with when it has none of its own; this run, and only while the
      ## folder listed stays
    pairSearch: tuple[job: JobId; path: string; panel: PanelId; by: CommandOrigin]
      ## the search for a file's partner running (`findPairWork`); `NoJob` for none
    pairAnswers: Table[string, PairAnswer]
      ## per file: what a search for its partner found (both ways round when it found one)
    stoppedWaiting: bool
      ## a stopped `.dat` is listed and new: Follow shows it after it has stayed so for
      ## `StoppedShowAfter` (`followNewest` says so), so the program looks again each frame
    followed: HashSet[string]
      ## files "Follow the latest" opened (each is shown once)
    followedUpTo: int64
      ## the modification time of the file "Follow the latest" showed last:
      ## an older one is never followed after it (it would step back in time)
    onDiskSaid: Table[string, string]
      ## per open file: what was said last of its changes
    records: StoreThread
      ## the store thread (`core/records/storethread`); none until `rememberFilesIn`
    recordsStore: StoreId ## the records database open now (`storeFor`)
    recordsState: StoreState ## where it stands; `ssClosed` until it is started
    recordsWhy: string ## `ssUnavailable`: why
    recordsPath: string ## its file
    recordsHome: string ## the configuration folder `rememberFilesIn` was given
    userRecordsPath: string ## the user's own database (`records/records.vsdb`)
    recordsSaid: bool ## that what is remembered cannot be kept was said
    writeSaid: bool ## that a write failed was said (until a write is made)
    shotStoreJobs: seq[JobId]
      ## stores and drops of a shot log's job rows still listed (`submitShotStore`,
      ## `submitShotStoreDelete`); cancelled in `leaveProject` before the project
      ## is forgotten
    surveyDbJobs: seq[JobId]
      ## fills and clears of the survey's job rows still listed (`submitSurveyFill`,
      ## `submitSurveyClear`); cancelled in `leaveProject` before the project is forgotten
    heldMail: seq[Msg]
      ## messages taken in while records were handed over (`handOverRecords`), not of the
      ## store thread: taken in by the next `drainInbox`, before what came since
    bound: Table[int64, Bound] ## by content id: the contents open files are bound to
    parked: Table[int64, FileEdits]
      ## by content id: the edits of a content no open file is bound to any more (its file was
      ## rewritten), given back with their history when a file is confirmed as it again
    recRequests: Table[uint64, RecWrite]
      ## by request id: what each request handed to the store thread was for
    refsHome: string
      ## the archive in force (`references` of the project, or the program's own)
    mainRefsHome: string ## the program's own archive
    refs: ReferenceIndex ## the archive in force, as last read
    mainRefs: ReferenceIndex ## the program's own, listed beside a project's
    chosenRef: string
      ## the reference the plots use; "" is none (a vibrator signature then
      ## uses the recorded reference, or the aux reference; a correlation draws nothing)
    lastFolderTried: (string, string)
      ## a project opened on the folder listed last (the first), and the data folder to list
      ## instead should that listing fail
    vibLayouts: seq[string]
      ## the vibrator signature's roles chosen by hand, per file layout, in force (the
      ## project's, else the settings'; `choiceText`)
    sessionHundreds: VibQcProfile
      ## without a project: the one 100 % force given in this run, kept as a project's profile
      ## keeps it (only its 100 % force fields are used); never saved
    refsLoaded: bool
    mainRefsLoaded: bool
    refsRev: int ## bumps when the archive or the choice changes, so a plot asks again
    correlateOn: bool ## the Seismic window shows the correlated record
    correlateNote: string ## a status sentence (no reference, a failure); not the hover
    profileNoted: bool ## the status line says the vibrator QC profile was stored
    profileNoteBase: VibQcProfile ## the stored profile as the Messages window last heard of it
    profileNoteAt: MonoTime ## when the stored profile last changed, once not yet said
    profileNoteFile: string ## the file of the window that changed it
    correlateSaid: string ## the sentence logged last, so the same one is not said again
    picksSaid: bool ## the picks sentence was said this run
    correlateLimit: int64
      ## a correlated copy larger than this many bytes is shown as a view, not held
    correlateRef: string ## the reference the derived view was made from
    correlateGen: uint64 ## bumps when a new correlation replaces one running
    correlate: CorrelateHold ## the correlation running; nil for none
    correlateRetired: seq[CorrelateHold]
      ## cancelled correlations kept until their jobs end, so the result is freed here
    refViews: seq[RefView] ## windows showing a reference, until closed
    pilotShown: PilotPreview ## the dialog's pilot of the record on show
    compareA, compareB: CompareSlot
      ## the two traces held for comparison; session only, not saved
    compareOptions: CompareOptions
    comparePicture: ComparePicture
    compareOpen: bool
    compareRevision: int
    compareGen: uint64
    comparePicGen: uint64 ## the picture ask in force; an older answer is dropped
    compareJobA, compareJobB, comparePicJob: JobId = NoJob
    remembered: PathList[Remembered]
      ## the files opened this run, by path, and where they stand in what is remembered
    memoryList: MemoryList
    memoryJob: JobId = NoJob ## the listing under way; `NoJob` for none
    memoryExpect: JobId = NoJob
      ## the listing whose result may be applied; a result asked before an import is not
    memoryRetired: HashSet[string]
      ## keys of the database an import replaced: Forget does not apply them to the new one
    vendor: VendorState
    gridDirs: seq[string]
      ## the folders of coordinate grid files the frontend gave, in order of preference
    memoryLooks: seq[JobId]
      ## the looks of the listing shown at its files (`lookWork`), the one
      ## under way last: what they post is taken, also late (a drive that
      ## answers again)
    lookGiven: seq[LookFolder]
      ## the folders the look under way was given, in its order
    memoryWork: seq[JobId]
      ## the identifications and hashes under way: they end quietly
    exports: seq[JobId] ## the exports of edits under way
    scalesNoted: string
      ## the file and sensors the Messages last summed up the physical-units conversion for
    scalesStamp: tuple[path: string; panel, project: int]
      ## what the summary was last looked at for, so a frame that changed none of it does no work
    editImports: seq[tuple[job: JobId; path: string; by: CommandOrigin; replace: bool;
      label: string]]
      ## the imports of edits under way: each job, and the file it is for
    notices: seq[Notice] ## the newest `MaxNotices`
    nextNotice: int
    traceReads: seq[tuple[job: JobId; keys: TraceKeys; rows: seq[HeaderRow];
      vendor: VendorShown]]
      ## traces read for agent control (`readTraceHeaders`), oldest first, until taken
    ownPositions: seq[tuple[session: SessionId; index: int; keys: TraceKeys; why: string]]
      ## receiver positions traces' own headers give (`askOwnPosition`), oldest first; a trace
      ## that gave none, or was not read (`why` says), is kept too, so it is not read again
    ownAsking: seq[tuple[session: SessionId; index: int]] ## those being read
    ownReadCount: int ## how many reads were started
    ownReadLimit*: int64 ## the size above which `ownPositionWork` opens no unsampled file
    mail: seq[Msg]
    indexCache: string ## the index cache folder; "" for none
    settings: Settings
    agentLevel*: AgentLevel = alKeep
      ## the level agent control runs at now. A save writes `kept.agent.level`,
      ## not this, unless a window set both
    askBook*: int
      ## the key of this state's asks; 0 until one is opened. Cleared on quit
    askPass*: int
      ## above 0 while an allowed ask is applied, so that write is not refused again
    moveOverlay: Overlay[StationMoves]
      ## station moves in effect when `on`; the document's otherwise
    ruleOverlay: Overlay[TraceRules]
      ## trace rules in effect when `on`; the document's otherwise
    subfolderOverlay: Overlay[bool]
      ## the subfolders choice in effect when `on` and a project is open
    patternOverlay: Overlay[CatalogHold[OutputPattern]]
      ## name patterns in effect when `on`; the document's otherwise
    textOverlay: Overlay[CatalogHold[OutputText]]
      ## text header templates in effect when `on`; the document's otherwise
    binaryOverlay: Overlay[CatalogHold[OutputBinary]]
      ## binary header sets in effect when `on`; the document's otherwise
    auxOverlay: Overlay[seq[AuxMarkEntry]]
      ## the auxiliary-mark sequence in effect when `on`
    sensorOverlay: Overlay[SensorTable]
      ## the sensor table in effect when `on`
    vibProfileOverlay: Overlay[VibQcProfile]
      ## the vibrator QC profile in effect when `on`
    vibWeightsOverlay: Overlay[VibJobWeights]
      ## the vibrator weights in effect when `on`
    deleteBy: Table[string, CommandOrigin]
      ## who asked to delete each reference, until the job reports
    notKept: bool
      ## the command just applied was a keep or a write not copied into a save
    keptUndo, keptRedo: seq[KeptStep]
      ## window edits of the overlaid lists, newest last; dropped with the overlays
    nextFile, nextPanel, nextBase: int
    tiles: seq[seq[Tile]] ## per panel, as `panels`: the newest last
    nextTile: uint64
    scratch: Workspace ## for the Float gain's level, on this thread
    inbox: Inbox
    disk: DiskIo ## writes the session log and the settings; none until needed
    closer: Closer ## closes the files the state lets go of; none until needed
    logFile: string ## the session log; "" for none
    logged: int ## the log's serial the session log has reached
    configDir: string ## where the settings and layouts are saved; "" for nowhere
    keepsSettings: bool ## the settings are saved there; false: their file is left alone
    savedLayouts: seq[SavedLayout] ## the layouts saved by name this run, kept in the list
    themeNames: seq[string] ## the theme files the frontend found (`offerThemes`)
    defaults: Settings ## what a reset goes back to
    settingsRev: int ## bumped on every change of `settings`
    kept: Settings ## the settings as the user left them by hand: what is saved (`keeps`)
    keptRev: int ## bumped on every change of `kept`
    savedRev: int ## the revision of `kept` saved last
    changedAt: MonoTime ## when `kept` last changed
    listedBy: CommandOrigin
      ## who asked for the listing: its folder goes to the recent ones kept
    openedBy: Table[string, CommandOrigin]
      ## per file open: who asked for it (a reopen after it changed is theirs)
    crsWarned: HashSet[string]
      ## the files (by path) already warned about for stating another coordinate system than
      ## the project's: one warning per file per run
    importsBy: seq[CommandOrigin]
      ## who asked for each settings import being read, oldest first
    arrangement: string ## how the windows are arranged now (the toolkit's text)
    windows: WindowBook ## the window book in effect
    keptWindows: WindowBook ## the window book a save writes
    windowsRev: int ## bumped when the book in effect changes
    layoutRev, layoutSaved: int
    layoutAt: MonoTime ## when the arrangement last changed
    layoutOnDisk: bool
      ## the current target's layout file is known to exist: it was loaded, or a write of it
      ## was handed to the disk thread. A default book is still written over it.
    persistAt: MonoTime ## the `now` of the last `persist`: the clock the retries follow
    saves: array[SavedDoc, SaveTrack] ## what the disk thread said of the saves handed to it
    layoutList: seq[SavedLayout]
    loaded: Layout ## the layout loaded last, for the frontend to show
    loads: int ## bumped each time a layout is loaded
    shotLogs: seq[LoadedShotLog]
      ## shot logs read this run, in the order they were imported or loaded
    follow: ShotFollow ## per loaded log, its index and its own last answer
    shotRows: ShotRows ## the rows chosen in a loaded shot log (`ckSelectShotRows`)
    stJob: JobId = NoJob
      ## the job that makes `stMap`, the traces of the file shown told to the rows of a log
    stSink: ShotTraceSink
    stKey: tuple[session, keys, log, revision: int]
      ## the file, its keys' revision, the log and its revision `stMap` (or the job) is for
    stMap: ShotTraceMap
    stHave: bool ## `stMap` is the answer for `stKey`
    stWant: int = -1
    stSelRev: int
      ## the trace selection's revision once the click `stWant` is for had made its changes: the
      ## answer is dropped when it is not the same (something else changed the selection)
    stShown: tuple[file, gather: int]
      ## the file and gather the main panel showed at that click: the answer does not jump when
      ## the user stepped to another record
    stRemoved: seq[int]
      ## rows taken out of the choice while the map was not ready: their traces are taken out
      ## when it answers
      ## the revision of the rows chosen whose traces are selected when the job answers; -1 none
    followTrace: int = -1
      ## last seismic trace hovered while this file is on show; -1 until one is
    followShown: int
      ## id of the file on show when `followTrace` was taken; 0 when none is
    shotLogsRev: int ## bumps when that list, or a log's view, changes
    nextShotId: int
    shotWork: seq[ShotLogWork]
      ## jobs reading or writing a shot log; the sink is read when the job ends
    jobs: Jobs
      ## Fields are destroyed last to first: the runners stop before
      ## anything a running job uses is freed.
    readers: seq[PanelReader]
      ## per panel, as `panels`; started when the panel first shows a file.
      ## Declared last: the readers stop (and end their holds) before the
      ## jobs and the files go.
    inspector: Inspector
      ## the Headers window's reader; started when it is first asked. Last:
      ## it stops (and ends its holds) first.
    leftInspectors: seq[Inspector]
      ## readers of the Headers window left stuck in a drive that does not
      ## answer, until they end (their holds with them)
    spectra: seq[SpectrumWindow]
      ## the live spectrum panel first, then the FFT windows in the order opened
    spectrumGen: uint64 ## the newest spectrum request's
    liveKey: LiveKey ## what the live panel asked for last
    spectrumReader: SpectrumReader
      ## computes the spectra; started when first asked. Last: it stops (and
      ## ends its holds) first.
    leftSpectrumReaders: seq[SpectrumReader]
      ## spectrum readers left stuck in a drive that does not answer
    plots: seq[AnalysisWindow] ## the analysis windows (New plot), in the order opened
    plotGen: uint64 ## the newest analysis request's
    analysisReader: AnalysisReader
      ## works the analysis windows out; started when first asked
    leftAnalysisReaders: seq[AnalysisReader]
      ## analysis readers left stuck in a drive that does not answer

proc addPanel*(state: var AppState; role = prSeismic): PanelId =
  ## Another trace panel, empty until a file is shown in it.
  result = PanelId(state.nextPanel)
  inc state.nextPanel
  state.panels.add Panel(id: result, role: role)
  state.tiles.add newSeq[Tile]()
  state.readers.add PanelReader()

proc initAppState*(logCapacity: Positive = DefaultLogCapacity;
    jobHistory: Natural = DefaultJobHistory; indexCache = "";
    watchEvery = WatchInterval): AppState =
  ## The state of a program with no file open and one empty panel
  ## (`MainPanel`), with both job lanes running. Marks the calling thread as
  ## the UI thread. `indexCache` is the folder for parseSEG's index caches
  ## (the frontend passes one under the cache directory; it is created when
  ## first needed); "" opens every file without one. The folder listed and
  ## the open files are looked at every `watchEvery` (`core/watch`).
  markUiThread()
  result = AppState(log: initMessageLog(logCapacity), inbox: initInbox(),
    batchSurvey: SurveyHolds(),
    jobs: initJobs(jobHistory), indexCache: indexCache, ownReadLimit: OwnReadLimit, nextFile: 1,
    nextPanel: int(MainPanel) + 1, nextTile: 1, scratch: initWorkspace(),
    files: FileList(job: NoJob), watchEvery: watchEvery, quietScan: NoJob, kindJob: NoJob,
    pairSearch: (NoJob, "", NoPanel, coWindow),
    preparing: (NoJob, ""), prepared: (NoJob, nil), memoryJob: NoJob,
    compareJobA: NoJob, compareJobB: NoJob, comparePicJob: NoJob,
    vendor: VendorState(job: NoJob), correlateLimit: MaxPrepareBytes, recordsState: ssClosed)
  result.panels.add Panel(id: MainPanel)
  result.tiles.add newSeq[Tile]()
  result.readers.add PanelReader()
  result.spectra.add SpectrumWindow(id: LiveSpectrum, chosen: soNothing,
    display: result.settings.spectrum.live, panel: MainPanel)

let ProgramStart* = getTime()
  ## when the program started: a temporary file of the store last written
  ## well before it is what a write cut short left (`DiskIo.sweep`)

const SaveRetry* = initDuration(seconds = 10)
  ## how long after a failed save of a document the next try waits, at the soonest

const SaveDelay* = initDuration(seconds = 1)
  ## settings are saved this long after their last change (and at shutdown)

proc diskIo(state: var AppState): lent DiskIo =
  ## The disk thread, started when first needed.
  if state.disk.isNil: state.disk = newDiskIo(state.inbox.poster)
  state.disk

proc release(state: var AppState; s: sink Session) =
  ## Lets go of `s`, which nothing reads any more: its file is closed on the
  ## closer's thread, never on this one (a share may hold a close).
  if s.isNil: return
  if state.closer.isNil: state.closer = newCloser()
  state.closer.drop(s)

proc folderWatch(state: var AppState): lent FolderWatch =
  ## The folder's watch, started when first needed.
  if state.watch.isNil: state.watch = newFolderWatch(state.inbox.poster, state.watchEvery)
  state.watch

proc logTo*(state: var AppState; dir: string) =
  ## From now on, writes the log to a new file in `dir`, this run's session
  ## log (`sessionLogPath`), off this thread, entries logged so far first;
  ## removes the oldest session logs there, keeping `KeptSessionLogs`.
  assertUiThread()
  discard state.diskIo
  state.logFile = sessionLogPath(dir)
  state.logged = state.log.nextSerial - state.log.len
  state.disk.prune(dir, SessionLogPrefix, SessionLogSuffix, KeptSessionLogs - 1,
    spare = state.logFile)

func logFile*(state: AppState): lent string {.inline.} =
  ## This run's session log; "" when the log is not written to a file.
  state.logFile

proc writeLog(state: var AppState) =
  ## Hands what was logged since the last call to the disk thread, which
  ## makes the lines: a line takes a few microseconds (the local time), a
  ## copy of the entry a fraction of that.
  if state.logFile.len == 0 or state.logged == state.log.nextSerial: return
  var text = ""
  let first = state.log.nextSerial - state.log.len
  if state.logged < first:
    text.add "(" & $(first - state.logged) & " messages were dropped before they " &
      "could be written)\n"
  var entries = newSeqOfCap[LogEntry](state.log.nextSerial - max(state.logged, first))
  for e in state.log.since(state.logged):
    entries.add e
  state.logged = state.log.nextSerial
  state.disk.append(state.logFile, text, "the session log", entries)

proc settingsFile*(state: AppState): string =
  ## Where the settings are saved; "" when they are not.
  if state.configDir.len == 0 or not state.keepsSettings: ""
  else: state.configDir / SettingsFileName

proc leapFilePath*(state: AppState): string =
  ## Where the leap-second table is saved; "" when settings are not kept.
  if state.configDir.len == 0 or not state.keepsSettings: ""
  else: leapPath(state.configDir)

proc keepSettingsIn*(state: var AppState; dir: string; loaded: LoadedSettings) =
  ## Takes the settings `loadSettings` read from `dir` and logs what it
  ## said; from now on, saves them in `dir`'s `SettingsFileName`, off this
  ## thread, `SaveDelay` after they last changed and at `shutdown` (unless
  ## `loaded` says they must not be: the file is left as it is).
  assertUiThread()
  for (severity, text) in loaded.notes:
    state.log.add(severity, "settings", text)
  state.settings = cleaned(loaded.settings)[0]
  state.jobs.setItemThreads(state.settings.itemThreads)
  state.kept = state.settings
  state.agentLevel = state.settings.agent.level
  if state.project.dir.len == 0: state.vibLayouts = state.settings.vibRoles
  state.defaults = cleaned(loaded.defaults)[0]
  state.configDir = dir
  state.keepsSettings = loaded.saveable
  inc state.settingsRev
  inc state.keptRev
  state.savedRev = if loaded.rewrite: state.keptRev - 1 else: state.keptRev
  state.changedAt = getMonoTime()
  discard state.diskIo

func shownTraces(state: AppState; panelIndex: int): (int, Slice[int])
proc resample(state: var AppState; k: int; relevel = false; readAhead = true)
proc queueOpenMoves(state: var AppState)
func stationMoves*(state: AppState): StationMoves
func traceRules*(state: AppState): TraceRules

proc dropHeld(state: var AppState; follow = true; roles = false) =
  ## Drops every session overlay. With `follow`, open files take the document
  ## again. A quit passes false: it must not start a job. With `roles`, plot
  ## roles in effect go back to what a save writes: the document's while a
  ## project is open, the settings' otherwise. A level drop asks for that.
  ## Closing a project does not: a choice remembered for the session stays.
  ## That restore is not itself a settings write.
  if roles:
    if state.project.dir.len > 0: state.vibLayouts = state.project.doc.vibRoles
    else:
      state.vibLayouts = state.kept.vibRoles
      state.settings.vibRoles = state.kept.vibRoles
  for loaded in state.shotLogs:
    if loaded.layoutSplit:
      loaded.layout = loaded.layoutKept
      loaded.layoutSplit = false
      loaded.undo.setLen 0
      loaded.redo.setLen 0
  let moves = state.moveOverlay.on
  let rules = state.ruleOverlay.on
  state.moveOverlay.on = false
  state.ruleOverlay.on = false
  state.subfolderOverlay.on = false
  state.patternOverlay.on = false
  state.textOverlay.on = false
  state.binaryOverlay.on = false
  state.auxOverlay.on = false
  state.sensorOverlay.on = false
  state.vibProfileOverlay.on = false
  state.vibWeightsOverlay.on = false
  state.keptUndo.setLen 0
  state.keptRedo.setLen 0
  if not follow: return
  if rules:
    inc state.rulesRevision
    for j in 0 ..< state.panels.len:
      if state.shownTraces(j)[0] >= 0: state.resample(j, relevel = true)
  if moves: state.queueOpenMoves()

proc useLiveAgentLevel*(state: var AppState; level: AgentLevel) =
  ## The level for this run, from the command line. What a save writes is
  ## left as it is. Below change, a session overlay is dropped.
  assertUiThread()
  if level < alChange: state.dropHeld(roles = true)
  state.agentLevel = level

proc saveNamed(state: var AppState; name, imgui: string) =
  ## Keeps `imgui` as the user's layout `name`, replacing one of that name.
  let path = layoutPath(state.configDir, name)
  state.diskIo.replace(path, layoutDocument(Layout(name: name, imgui: imgui,
    windows: state.keptWindows)),
    "the layout \"" & name & "\"", done = "Layout \"" & name & "\" saved in " & path & ".")
  state.layoutList = state.layoutList.added(SavedLayout(name: name, path: path))
  state.savedLayouts.add SavedLayout(name: name, path: path)

proc keepLayoutsIn*(state: var AppState; dir: string; presetDirs: openArray[string]) =
  ## From now on, saves the arrangement in `dir`'s `LayoutFileName` (a
  ## moment after it changes, and at `shutdown`) and named layouts in its
  ## `layouts/`; lists those and the presets in `presetDirs`' `layouts/`.
  assertUiThread()
  if state.configDir.len == 0: state.configDir = dir
  state.diskIo.listLayouts(dir, @presetDirs) # off this thread: the folders may be slow

proc offerThemes*(state: var AppState; names: seq[string]) =
  ## The themes the frontend can draw in (its theme files' names, as View >
  ## Theme lists them): `ckTheme` takes one of them, and agents are told.
  state.themeNames = names

func themeNames*(state: AppState): lent seq[string] {.inline.} =
  ## The themes `offerThemes` gave; none when no frontend said.
  state.themeNames

func layouts*(state: AppState): lent seq[SavedLayout] {.inline.} =
  ## The layouts that can be loaded: the user's, then the presets.
  state.layoutList

func loadedLayout*(state: AppState): lent Layout {.inline.} =
  ## The layout loaded last (`ckLoadLayout`, `ckImportLayout`): the
  ## frontend arranges its windows so when `layoutLoads` goes up.
  state.loaded

func layoutLoads*(state: AppState): int {.inline.} =
  ## Bumped each time a layout is loaded.
  state.loads

func windows*(state: AppState): WindowBook {.inline.} =
  ## The window book in effect: the windows' job settings.
  state.windows

func keptWindows*(state: AppState): WindowBook {.inline.} =
  ## The window book a save writes.
  state.keptWindows

func windowsRevision*(state: AppState): int {.inline.} =
  ## Bumped when the window book in effect changes.
  state.windowsRev

proc mapFileToken*(dir, path: string): string =
  ## The project-relative path a map layer is named by in the window book, when `path`
  ## is inside the project folder `dir`. "" when there is no project, or the file is
  ## outside it: that layer's size and tick last the session only.
  if dir.len == 0 or path.len == 0 or not isInside(path, dir): return
  let rel = placeOf(dir, path).path
  if rel.isMapToken: result = rel

proc clearMapLayerChoices(state: var AppState) =
  ## The size and tick of every map layer the book can name, gone. A project open
  ## replaces the book, and those of the one before must not carry across. A tick the
  ## book does not keep (the highlight, a file the project does not hold) lasts the
  ## session. Not a layout save.
  let dir = state.project.dir
  var hidden: seq[MapLayerKey] = @[]
  var dropped = false
  for key in state.map.hidden:
    if mapFileToken(dir, key.path).len == 0: hidden.add key
    else: dropped = true
  if hidden.len != state.map.hidden.len: state.map.hidden = hidden
  var kept = initTable[MapLayerKey, float32]()
  for key, scale in state.map.scales:
    if mapFileToken(dir, key.path).len == 0: kept[key] = scale
    else: dropped = true
  if kept.len != state.map.scales.len: state.map.scales = kept
  if dropped: inc state.map.revision

proc adoptMapFile(state: var AppState; origin: LayerOrigin; path: string;
    resetMissing = false) =
  ## The book's size and tick for `path`, onto the loaded layer, without a layout save.
  ## A file outside the project is left as it is. With `resetMissing`, a layer the book
  ## does not name is shown at scale 1: the live map and the book agree.
  let token = mapFileToken(state.project.dir, path)
  if token.len == 0: return
  let kind = case origin
    of loSurveyFile: mbkSurvey
    of loTraces: mbkTraces
    of loShotLog: mbkShotLog
  let layerKind = case origin
    of loSurveyFile: mlSurveyFile
    of loTraces: mlTraces
    of loShotLog: mlShotLog
  for role in PointRole:
    let bookRole = if role == prReceiver: mbrReceiver else: mbrSource
    let key = MapLayerKey(kind: layerKind, path: path, role: role)
    let at = state.windows.mapAt(token, bookRole, kind)
    if at < 0:
      if resetMissing:
        if not state.map.shown(key): state.map.show(key, true)
        if state.map.scaleOf(key) != 1'f32: state.map.setScale(key, 1)
    else:
      let e = state.windows.mapLayers[at]
      if state.map.shown(key) != e.shown: state.map.show(key, e.shown)
      if state.map.scaleOf(key) != e.scaleOf: state.map.setScale(key, e.scaleOf)

proc adoptLoadedMap(state: var AppState; resetMissing = false) =
  ## By index: a survey layer is large, and only its origin and path are read.
  ## `resetMissing`: a loaded layer the book does not name is shown at scale 1.
  let n = state.survey.layers.len
  for i in 0 ..< n:
    state.adoptMapFile(state.survey.layers[i].origin, state.survey.layers[i].path,
      resetMissing)

proc agreePatchedMap(state: var AppState; patch: MapPatch) =
  ## After a window settings map patch: the session's memory of each patched layer
  ## agrees with the book, loaded or not. A layer the book does not name (back to
  ## untouched) forgets the size and the tick remembered for that key. A file the
  ## project does not hold is left as it is: a size set for the session only survives
  ## the file being unloaded and loaded again.
  let dir = state.project.dir
  if dir.len == 0: return
  for e in patch.layers:
    if not e.file.isMapToken: continue
    let layerKind = case e.kind
      of mbkSurvey: mlSurveyFile
      of mbkTraces: mlTraces
      of mbkShotLog: mlShotLog
    let role = if e.role == mbrReceiver: prReceiver else: prSource
    var keys: seq[MapLayerKey] = @[]
    for key in state.map.hidden:
      if key.kind == layerKind and key.role == role and mapFileToken(dir, key.path) == e.file:
        keys.add key
    for key in state.map.scales.keys:
      if key.kind == layerKind and key.role == role and mapFileToken(dir, key.path) == e.file and
          key notin keys:
        keys.add key
    let at = state.windows.mapAt(e.file, e.role, e.kind)
    if at < 0:
      for key in keys:
        if not state.map.shown(key): state.map.show(key, true)
        if state.map.scaleOf(key) != 1'f32: state.map.setScale(key, 1)
    else:
      let entry = state.windows.mapLayers[at]
      for key in keys:
        if state.map.shown(key) != entry.shown: state.map.show(key, entry.shown)
        if state.map.scaleOf(key) != entry.scaleOf: state.map.setScale(key, entry.scaleOf)

proc takeWindows*(state: var AppState; book: WindowBook) =
  ## Makes `book` the window book in effect and the one a save writes,
  ## without marking a save. A start and a project open use it. Map layer sizes and
  ## ticks the book keeps follow it, and do not carry across from the one it replaces.
  ## A tick the book does not keep lasts the session.
  assertUiThread()
  if state.windows != book or state.keptWindows != book:
    state.windows = book
    state.keptWindows = book
    inc state.windowsRev
  state.clearMapLayerChoices()
  state.adoptLoadedMap()

proc noteLayoutFile*(state: var AppState) =
  ## The layout file of the current target was read. A later save rewrites it even when
  ## the book is back at the defaults, without looking at the disk on this thread.
  assertUiThread()
  state.layoutOnDisk = true

func arrangement*(state: AppState): lent string {.inline.} =
  ## How the windows are arranged, as the frontend last said (`ckLayout`).
  state.arrangement

func settingsRevision*(state: AppState): int {.inline.} =
  ## Bumped on every change of the settings.
  state.settingsRev

func itemThreads*(state: AppState): int =
  ## Files one folder report reads at once now (`Settings.itemThreads`, or the automatic number).
  state.jobs.itemThreads

func held(t: SaveTrack; rev: int; now: MonoTime): bool =
  ## Whether the save of revision `rev` waits for its retry time: that very revision failed
  ## lately. A newer revision is not held.
  t.failed and t.failedRev == rev and now < t.retryAt

proc handing(state: var AppState; doc: SavedDoc; name: string): int =
  ## Notes that a save of `doc` goes to the disk thread, whose outcome comes (`takeSaved`);
  ## the number of this handing, which the outcome carries back.
  inc state.saves[doc].serial
  state.saves[doc].inFlight = true
  state.saves[doc].name = name
  state.saves[doc].serial

proc forgetSaves(state: var AppState) =
  ## The project's document and the window layout are another file now (a project opened
  ## or left): the outcome of a save of the old one is no longer news.
  for doc in [sdLayout, sdProject]:
    inc state.saves[doc].serial
    state.saves[doc].inFlight = false
    state.saves[doc].failed = false
    state.saves[doc].warned = false

proc saveSettings(state: var AppState; first = false) =
  ## Hands the settings to the disk thread; `first`: before what waits there.
  let file = state.settingsFile
  if file.len > 0:
    state.disk.replace(file, settingsDocument(state.kept), "the settings", first = first,
      report = sdSettings, revision = state.keptRev,
      serial = state.handing(sdSettings, "the settings"))
  state.savedRev = state.keptRev

proc saveArrangement(state: var AppState; first = false) =
  ## Hands the window layout to the disk thread; `first`: before what waits
  ## there. While a project is open, it is the project's (in its folder).
  ## A book that is not the default is written even when the arrangement is
  ## still empty, so a window setting is not lost. A file already known to exist
  ## is rewritten even when the book is back at the defaults, so a layer returned
  ## to untouched does not stay in the file. That is remembered from the load and
  ## from a write handed here, never looked up on this thread. A read-only project
  ## is not written.
  let book = state.keptWindows
  if state.arrangement.len > 0 or book != WindowBook() or state.layoutOnDisk:
    let doc = layoutDocument(Layout(imgui: state.arrangement, windows: book))
    if state.project.dir.len > 0:
      if not state.project.readOnly:
        state.diskIo.replace(state.project.dir / ProjectLayoutName, doc,
          "the project's window layout", first = first, report = sdLayout,
          revision = state.layoutRev,
          serial = state.handing(sdLayout, "the project's window layout"))
        state.layoutOnDisk = true
    elif state.configDir.len > 0:
      state.disk.replace(state.configDir / LayoutFileName, doc, "the window layout",
        first = first, report = sdLayout, revision = state.layoutRev,
        serial = state.handing(sdLayout, "the window layout"))
      state.layoutOnDisk = true
  state.layoutSaved = state.layoutRev

proc saveProject(state: var AppState; first = false; again = false) =
  ## Hands the project's document to the disk thread, when it changed (or `again`: its
  ## last save has not reported yet); `first`: before what waits there. A project opened
  ## read-only is never written.
  template p: untyped = state.project
  if p.dir.len > 0 and not p.readOnly and (p.docRev != p.savedRev or again):
    let (text, why) = projectDocumentChecked(p.doc)
    if why.len > 0:
      if p.refusedRev != p.docRev: state.log.add(sevError, "project", why)
      p.refusedRev = p.docRev
      return # stays marked as needing a save
    state.diskIo.replace(documentOf(p.dir), text, "the project " & p.doc.name, first = first,
      report = sdProject, revision = p.docRev,
      serial = state.handing(sdProject, "the project " & p.doc.name))
  p.savedRev = p.docRev

func needsSave*(state: AppState; doc: SavedDoc): bool =
  ## Whether `doc` holds a change that is not yet known to be written: not handed to the
  ## disk thread, or handed and not reported, or reported failed (it is tried again).
  case doc
  of sdSettings: state.savedRev != state.keptRev or state.saves[doc].inFlight
  of sdLayout: state.layoutSaved != state.layoutRev or state.saves[doc].inFlight
  of sdProject:
    state.project.docRev != state.project.savedRev or state.saves[doc].inFlight
  of sdNone: false

func saveSerial*(state: AppState; doc: SavedDoc): int {.inline.} =
  ## Which handing of `doc` to the disk thread was the last (its outcome carries it).
  state.saves[doc].serial

func savePending*(state: AppState; doc: SavedDoc): bool {.inline.} =
  ## Whether a save of `doc` was handed to the disk thread and its outcome has not come in.
  state.saves[doc].inFlight

proc takeSaved(state: var AppState; m: Msg) =
  ## The disk thread wrote a saved document, or could not (it has said why, once). A failure
  ## makes the document need a save again, tried after `SaveRetry` (`persist`) and at the
  ## quit; a success after a failure says so.
  assertUiThread()
  let doc = m.outcomeDoc
  template t: untyped = state.saves[doc]
  if m.outcomeSerial != t.serial: return # of an older save: the newer one will report
  t.inFlight = false
  if m.outcomeOk:
    if t.warned:
      state.log.add(sevInfo, "files", "Saved " & t.name & " after an earlier failure.")
    t.warned = false
    t.failed = false
  else:
    t.warned = true
    case doc
    of sdSettings:
      if state.savedRev == m.outcomeRev: state.savedRev = m.outcomeRev - 1
    of sdLayout:
      if state.layoutSaved == m.outcomeRev: state.layoutSaved = m.outcomeRev - 1
    of sdProject:
      if state.project.savedRev == m.outcomeRev: state.project.savedRev = m.outcomeRev - 1
    of sdNone: discard
    t.failed = true
    t.failedRev = m.outcomeRev
    t.retryAt = (if state.persistAt == MonoTime(): getMonoTime() else: state.persistAt) +
      SaveRetry

# ----------------------------------------------------------- file memory --

proc loadReferences(state: var AppState; folder: string; main: bool)

proc rememberFilesIn*(state: var AppState; dir: string) =
  ## From now on, remembers the trace edits of the files opened (the user's
  ## own: `keeps`) and what the user forces them to be treated as, in a records database
  ## under `dir`/`records` (`core/records`), by each file's content, and brings them
  ## back when a file of that content is opened again, under any name. With no project, or a
  ## read-only or id-less one, that is `dir`/`records/records.vsdb`. A writable project with
  ## an id uses its own database under `dir`/`records/projects`, opened when the project is
  ## (`adoptRecords`). One written by an older version, the user's or a project's, is
  ## renamed aside beside itself and a new empty one starts. A read-only project's own
  ## database is not renamed. The database is opened on the store thread, started here; what that
  ## comes to arrives as `mkRecordsState`. Without it nothing is remembered.
  assertUiThread()
  if state.records.isNone: state.records = newStoreThread(state.inbox.poster)
  elif state.recordsStore != NoStore: discard state.records.closeStore(state.recordsStore)
  state.recordsHome = dir
  state.userRecordsPath = dir / RecordsFolder / RecordsFile
  state.recordsPath = state.userRecordsPath
  (state.recordsState, state.recordsWhy, state.recordsSaid) = (ssOpening, "", false)
  state.recordsStore = state.records.openStore(state.recordsPath, skUser)
  if state.recordsStore == NoStore:
    (state.recordsState, state.recordsWhy) = (ssUnavailable, "the store thread has stopped")
  state.mainRefsHome = referencesFolder(dir)
  if state.project.dir.len == 0:
    state.refsHome = state.mainRefsHome
    state.chosenRef = state.settings.referenceId
    state.vibLayouts = state.settings.vibRoles
    state.loadReferences(state.mainRefsHome, main = true)

func recordsStatus*(state: AppState): tuple[state: StoreState; path, why: string] =
  ## Where the records database stands (`ssClosed`: nothing is remembered in this run), its
  ## file, and why it cannot be used when it cannot.
  (state.recordsState, state.recordsPath, state.recordsWhy)

func recordsFile*(state: AppState): string =
  ## The records database's file; "" when nothing is remembered in this run.
  if state.records.isNone: "" else: state.recordsPath

func references*(state: AppState): lent ReferenceIndex {.inline.} =
  ## The reference archive in force, as last read.
  state.refs

func mainReferences*(state: AppState): lent ReferenceIndex {.inline.} =
  ## The program's own reference archive, listed beside a project's.
  state.mainRefs

func chosenReference*(state: AppState): string {.inline.} =
  ## The reference the plots use; "" is none.
  state.chosenRef

proc setCorrelateLimit*(state: var AppState; bytes: int64) =
  ## A correlated copy of more than `bytes` bytes is not held in memory: Correlate then
  ## shows a view that correlates what is read. Starts at `MaxPrepareBytes`.
  state.correlateLimit = bytes

func correlateOn*(state: AppState): bool {.inline.} =
  ## Whether the Seismic window is set to show the correlated record.
  state.correlateOn

func correlateNote*(state: AppState): string {.inline.} =
  ## A sentence for the status line while correlating; "" for none. Not the hover.
  state.correlateNote

func profileNoted*(state: AppState): bool {.inline.} =
  ## Whether the status line should say the vibrator QC profile was stored.
  state.profileNoted

func correlating*(state: AppState): bool {.inline.} =
  ## Whether a correlation is running.
  not state.correlate.isNil and state.correlate.job != NoJob

func referencesHome*(state: AppState): string {.inline.} =
  ## The folder of the archive in force; "" when none was set.
  state.refsHome

func referencesLoaded*(state: AppState): bool {.inline.} =
  ## Whether the archive in force has been read this run.
  state.refsLoaded

func pilotPreview*(state: AppState): lent PilotPreview {.inline.} =
  ## The pilot of the record on show that the Generate dialog asked for.
  state.pilotShown

func refViews*(state: AppState): lent seq[RefView] {.inline.} =
  ## The windows showing a reference.
  state.refViews

func referenceArchiveTitle*(state: AppState): string =
  ## Which archive the window shows: the project's name, or the main one.
  if state.project.dir.len > 0: "project " & state.project.doc.name else: "main"

func keyOf(state: AppState; path: string): string =
  ## The key of `edits` of the file at `path`: the file on disk (a derived
  ## session's origin), or that of another path of the same file opened this
  ## run (`linkSame`).
  let path = diskOf(path)
  state.editKey.getOrDefault(path, path)

func editKeyOf*(state: AppState; path: string): string =
  ## The key of `edits` for the file open under `path`: that of the file on disk or, for a
  ## derived session, of the file it was derived from. A receiver gather's is its own, which
  ## no file's is.
  state.keyOf(path)

const NoContent = ContentId(0)

func rememberedAt(state: AppState; path: string): int =
  let path = diskOf(path)
  state.remembered.find(path)

func storeFor(state: AppState; path: string): StoreId =
  ## The records database the records of the file at `path` go to: the one open now (a
  ## writable project's own, or the user's).
  state.recordsStore

const ImportReplaces* =
  "This computer's edits, kills and marks are replaced, including writes still queued and the undo history. They are dropped with the old database, not replayed onto the new one. Open files show the copy's records, with no restart. The project folder is not changed."

proc folderCopyWhy*(state: AppState): string =
  ## Why Import is off, from the folder copy last looked at on the disk thread. "" when
  ## that copy is there. "checking" until the first answer; a folder that does not answer
  ##   stays "checking" or says so.
  if state.folderCopyState == "yes": return ""
  if state.folderCopyState == "no": return "The project folder has no records copy"
  if state.folderCopyState == "silent": return "the folder does not answer"
  "checking"

proc importQuestion*(state: AppState): string =
  ## What Import asks, with the folder copy's date and size and the local file's last
  ## change, from the look the disk thread posted. It does not stat either file.
  let copyBit = if state.folderCopyState == "yes":
      "from " & state.folderCopyAt & " (" & state.folderCopySize & ")"
    elif state.folderCopyState == "no": "not there"
    elif state.folderCopyState == "silent": "not answering"
    else: "still being checked"
  let localBit = if state.localAt.len > 0: state.localAt else: "checking"
  "Replace this computer's records with the project folder's copy?\n\nThe folder's copy is " &
    copyBit & ". This computer's records were last changed " & localBit &
    ".\n\n" & ImportReplaces

proc askFolderCopy(state: var AppState) =
  ## Asks the disk thread whether the project folder holds a records copy, and the local
  ## file's date. A look already waiting for this folder is replaced.
  if state.project.dir.len == 0:
    state.folderCopyState = ""
    state.folderCopyPending = false
    return
  inc state.folderCopySerial
  state.folderCopyPending = true
  if state.folderCopyState.len == 0: state.folderCopyState = "checking"
  state.diskIo.statCopies(state.project.dir / FolderCopyName, state.recordsPath,
    state.folderCopySerial)

proc refreshFolderCopy*(state: var AppState) =
  ## Asks again when the Project menu or the confirmation is about to show the copy, unless
  ## a look is already on its way.
  if state.folderCopyPending: return
  state.askFolderCopy()

proc takeFolderCopy(state: var AppState; text: string) =
  ## The disk thread's look at the folder copy and the local file. An older look is dropped,
  ## and so is any look once no project is open.
  if state.project.dir.len == 0: return # inProject, which is defined further down
  let p = text.split('\t')
  if p.len < 7: return
  var serial = 0
  try: serial = parseInt(p[0])
  except ValueError: return
  if serial != state.folderCopySerial: return
  state.folderCopyPending = false
  proc words(status, size, unix: string): tuple[at, size: string] =
    if status != "yes":
      let at = if status == "silent": "does not answer" else: "not there"
      return (at, "")
    var n = 0'i64
    var sz = 0'i64
    try:
      n = parseBiggestInt(unix)
      sz = parseBiggestInt(size)
    except ValueError:
      return ("not there", "")
    let c = fromUnix(n).local
    (intToStr(c.year, 4) & "-" & intToStr(ord(c.month), 2) & "-" &
      intToStr(c.monthday, 2) & " " & intToStr(c.hour, 2) & ":" & intToStr(c.minute, 2),
      sizeWords(sz))
  let copy = words(p[1], p[2], p[3])
  let local = words(p[4], p[5], p[6])
  state.folderCopyState = if p[1] == "yes": "yes" elif p[1] == "silent": "silent" else: "no"
  state.folderCopyAt = copy.at
  state.folderCopySize = copy.size
  state.localAt = local.at

func recordsOn(state: AppState): bool =
  ## Whether records are looked up and written in this run: the database is open, or opening
  ## (what is asked meanwhile waits for the open).
  not state.records.isNone and state.recordsState in {ssOpening, ssReady}

proc importRunning*(state: AppState): bool =
  ## Whether a records-database import is held, queued or still running.
  if state.importHold: return true
  if state.importJob == NoJob: return false
  if state.jobs.workingOn(state.importJob): return true
  for info in state.jobs.active:
    if info.id == state.importJob: return true

proc backupRunning*(state: AppState): bool =
  ## Whether a records-database backup is queued or still running.
  if state.backupJob == NoJob: return false
  if state.jobs.workingOn(state.backupJob): return true
  for info in state.jobs.active:
    if info.id == state.backupJob: return true

proc recordsAccess*(state: AppState): RecordsAccess =
  ## The way to the records database for a job; none when nothing is remembered in this run.
  if state.recordsOn: RecordsAccess(link: state.records.link, store: state.recordsStore)
  else: RecordsAccess()

func remembering*(state: AppState; path: string): tuple[state: RecordState;
    content: int64; identity: FileIdentity; looking: bool] =
  ## Where the file at `path` (opened this run) stands in what is remembered: its state, its
  ## content's id in the records database (0 for none), its identity as known, and whether a
  ## job of it is still under way. `rsSession` for a file not opened.
  result.state = rsSession
  let i = state.rememberedAt(path)
  if i >= 0:
    let r = state.remembered[i]
    result = (r.state, int64(r.content), r.identity, r.job != NoJob or r.hashJob != NoJob)

func treatInForce(state: AppState; path: string): TreatAs =
  ## What jobs use as the file's forced treatment: what the commands set and what the file's
  ## hash confirmed, never what a listing found in a document not yet confirmed.
  state.treats.getOrDefault(path)

func forcedKinds*(state: AppState): Table[string, RecordingKind] =
  ## The kind the user set for each file, by canonical path: what a slice of a folder and the
  ## reports that tell shot gathers from receiver gathers treat the files as, over the kind
  ## told from the file; only what jobs use (`treatInForce`).
  for path, t in state.treats:
    if t.kind.isSome: result[path] = t.kind.get

func shownTreat(state: AppState; path: string): TreatAs =
  ## What the file is shown as treated as: what is in force, and under it, for the parts none
  ## of it sets, what a listing found in a document not yet confirmed.
  result = state.treats.getOrDefault(path)
  let p = state.treatsPending.getOrDefault(path)
  if result.kind.isNone: result.kind = p.kind
  if result.grouping.isNone: result.grouping = p.grouping
  if result.subSort.isNone: result.subSort = p.subSort

func pendingParts(state: AppState; path: string): set[TreatPart] =
  ## The parts of the choice shown for the file at `path` (canonical) that no job uses yet: a
  ## listing found them in a document that may be another content's (`treatsPending`).
  let p = state.treatsPending.getOrDefault(path)
  if p.kind.isSome: result.incl tpKind
  if p.grouping.isSome: result.incl tpGrouping
  if p.subSort.isSome: result.incl tpSubSort

func showTreat(state: AppState; e: var FileEntry) =
  e.treat = state.shownTreat(e.path)
  e.treatPending = state.pendingParts(e.path)

proc loadTreat(state: var AppState; path: string; t: TreatAs; pending = false) =
  ## What the store keeps of what the user forced for the file at `path`, as its document was
  ## read: by the kinds of a listing (`takeKinds`), or with the document an open takes
  ## (`applyRecord`). A choice made by a command this session stays.
  let own = state.treatsOwn.getOrDefault(path)
  if pending:
    # (only the parts no command of this session set)
    let rest = t.merged(TreatAs(), own)
    if rest.isSet: state.treatsPending[path] = rest else: state.treatsPending.del path
    if path notin state.treatsTouched:
      state.treats.del path
      state.treatsKept.del path
  else:
    state.treatsPending.del path
    # (the commands' parts stay over what the document says)
    let now = t.merged(state.treats.getOrDefault(path), own)
    let kept = t.merged(state.treatsKept.getOrDefault(path),
      state.treatsOwnKept.getOrDefault(path))
    if now.isSet: state.treats[path] = now else: state.treats.del path
    if kept.isSet: state.treatsKept[path] = kept else: state.treatsKept.del path
  let i = state.files.find(path)
  if i >= 0:
    let shown = state.shownTreat(path)
    if state.files.entries[i].treat != shown or
        state.files.entries[i].treatPending != state.pendingParts(path):
      state.showTreat(state.files.entries[i])
      state.files.changedAt(i)

func knownIdentity(state: AppState; path: string): FileIdentity =
  ## The identity of the file at `path` as this run knows it: an open file's, with the hash of
  ## every byte only when one was taken.
  let i = state.rememberedAt(path)
  if i >= 0 and state.remembered[i].identity.fullKnown: state.remembered[i].identity
  else: FileIdentity()

proc hashFile(state: var AppState; i: int) =
  ## Hashes every byte of `remembered[i]`'s file, on the lane of hashes (a
  ## large file's hash never holds the background work), unless that is
  ## known or under way.
  template r: untyped = state.remembered[i]
  if r.state notin {rsReading, rsLookingUp, rsSession} and not r.identity.fullKnown and
      r.hashJob == NoJob:
    let name = r.path.extractFilename
    r.hashWhy = ""
    r.hashJob = state.jobs.submit(JobSpec(title: "Confirm what " & name & " holds",
      lane: jlHashes), fullHashWork(r.path, FileIdentity(size: r.identity.size,
      quick: r.identity.quick), r.modified, state.inbox.poster))
    state.memoryWork.add r.hashJob

proc sendRecords(state: var AppState; ops: seq[WriteOp]; kind: RecWriteKind;
    content = NoContent; path = ""): RequestId =
  ## Hands writes to the store thread, for the database of `path`'s records; what they come to
  ## is taken in `takeRecords`.
  result = state.records.send(writeRequest(state.storeFor(path), ops))
  if result != NoRequest:
    state.recRequests[uint64(result)] = RecWrite(kind: kind, content: content, path: path)

proc readOnlyProject(state: AppState): bool =
  ## A project is open and another program has it: nothing is written into
  ## its store (what is remembered is kept in memory for the session).
  state.project.dir.len > 0 and state.project.readOnly

proc boundPath(state: AppState; c: ContentId): int =
  ## A file open this run that is bound to content `c` (`rsConfirmed`); -1 for none.
  result = -1
  for i in 0 ..< state.remembered.len:
    if result < 0 and state.remembered[i].state == rsConfirmed and
        state.remembered[i].content == c:
      result = i

proc makeContent(state: var AppState; i: int) =
  ## Makes the content of `remembered[i]`'s file (no remembered one is its own, `rsNew`) at
  ## its first kept edit or choice, seen at its path, with its edits in the same write (one
  ## transaction: a content is never left made without them): the files that share its
  ## edits are bound to it once it is made (`takeMade`). Without its full hash it is never
  ## taken for another content of its size and ends (`makeContentAt`).
  template r: untyped = state.remembered[i]
  if r.state != rsNew or r.making != NoRequest or r.content != NoContent: return
  var traces = 0
  for s in state.sessions:
    if not s.derived and s.diskPath == r.path: traces = s.len
  let full = if r.identity.fullKnown: some(r.identity.full) else: none(uint64)
  let key = state.keyOf(r.path)
  let kept = if key in state.edits: state.edits[key].kept else: EditLists()
  let sentRev = if key in state.edits: state.edits[key].keptRevision else: 0
  let now = nsOf(getTime())
  let op = if kept.isEmpty: makeOp(r.identity.size, r.identity.quick, full, traces, now,
      r.path, r.path.extractFilename, nsOf(r.modified))
    else: makeOp(r.identity.size, r.identity.quick, full, traces, now, r.path,
      r.path.extractFilename, nsOf(r.modified), kept)
  let id = state.records.send(writeRequest(state.storeFor(r.path), @[op]))
  if id != NoRequest:
    state.recRequests[uint64(id)] = RecWrite(kind: rwMake, path: r.path, sent: kept,
      sentRev: if kept.isEmpty: -2 else: sentRev)
  for x in state.remembered.mitems:
    if x.state == rsNew and x.content == NoContent and state.keyOf(x.path) == key:
      x.making = id

proc writeEdits(state: var AppState; c: ContentId; e: FileEdits; path: string) =
  ## Hands the store thread content `c`'s edits as `e` keeps them now, when they changed since
  ## they were last written: one write in flight at a time, the next once its answer came (a
  ## write handed over before the answer would be taken over another program's write,
  ## `queries.writeEdits`); never one of a row this version cannot read, nor of a content
  ## being joined into another.
  template b: untyped = state.bound[int64(c)]
  if b.unreadable or b.joining or b.writing != NoRequest:
    discard
  elif b.revision == 0 and e.kept.isEmpty:
    b.savedRev = e.keptRevision # (no row, and nothing to keep: none is made)
  elif e.keptRevision != b.savedRev:
    let id = state.sendRecords(@[editsOp(c, b.revision, e.kept, nsOf(getTime()), b.extra)],
      rwEdits, c, path) # (made into a row on the store thread)
    if id != NoRequest:
      (b.writing, b.sent, b.sentRev) = (id, e.kept, e.keptRevision)

proc storeEdits(state: var AppState) =
  ## Hands the store thread the edits of every file open this run whose kept edits changed
  ## since they were last written (`writeEdits`, one write a content), and of the contents
  ## parked when their file was rewritten (what they kept is written too); a file no
  ## remembered content is its own has its content made first (`makeContent`). Called once a
  ## frame, so a crash loses at most a frame's edits. A run that remembers nothing keeps them
  ## for the session.
  if state.importHold or not state.recordsOn: return
  var done = initHashSet[int64]()
  for i in 0 ..< state.remembered.len:
    let key = state.keyOf(state.remembered[i].path)
    let c = state.remembered[i].content
    if key in state.edits:
      case state.remembered[i].state
      of rsNew:
        if c == NoContent and not state.edits[key].kept.isEmpty: state.makeContent(i)
      of rsConfirmed:
        if int64(c) notin done and int64(c) in state.bound:
          done.incl int64(c)
          state.writeEdits(c, state.edits[key], state.remembered[i].path)
      else: discard
  for c, e in state.parked:
    if c notin done and c in state.bound: state.writeEdits(ContentId(c), e, "")

func unwritten(state: AppState): seq[string] =
  ## The names of the files whose kept edits are not known to be written (handed over and
  ## answered); an earlier content parked unwritten is named after the file it was seen as.
  for r in state.remembered:
    let key = state.keyOf(r.path)
    if key in state.edits and r.state in {rsNew, rsConfirmed}:
      let e = state.edits[key]
      let missing = if r.state == rsNew: not e.kept.isEmpty
        else: int64(r.content) in state.bound and
          not state.bound[int64(r.content)].unreadable and
          state.bound[int64(r.content)].savedRev != e.keptRevision
      if missing and r.path.extractFilename notin result:
        result.add r.path.extractFilename
  for c, e in state.parked:
    if c in state.bound and state.bound[c].savedRev != e.keptRevision and
        not state.bound[c].unreadable:
      result.add "an earlier content (" & keptWords(e.kept) & ")"

proc takeRecords(state: var AppState; m: sink Msg)
proc reopenIfImportClosed(state: var AppState; store: StoreId)

const HandOverWait* = initDuration(seconds = 2)
  ## how long a project's opening or closing waits for the edits handed to the store thread

proc handOverRecords(state: var AppState; wait: Duration): seq[string] =
  ## Hands the store thread every edit not written yet and waits, at most `wait` in all, for
  ## the answers of every write in flight, taking them in as the session does (a conflict
  ## merged and written again, a content made, a content gone made again); what else comes
  ## meanwhile is kept for the next `drainInbox` (`heldMail`). Returns the names of the files
  ## whose edits are not known to be written then (`unwritten`): the caller says so. Used at
  ## the quit and when a project opens or closes: a project change so waits on the UI thread,
  ## at most `HandOverWait` (2 s) when the store thread is slow, bounded and said. The wait
  ## looks at the inbox every millisecond (`Inbox` has no wait of its own to sleep on).
  if not state.recordsOn: return
  let deadline = getMonoTime() + wait
  var got: seq[Msg] = @[]
  while true:
    state.storeEdits()
    var waiting = false
    for w in state.recRequests.values:
      if w.kind in {rwEdits, rwMake, rwRemake, rwJoin}: waiting = true
    if (not waiting and state.unwritten.len == 0) or getMonoTime() >= deadline or
        not state.recordsOn:
      break
    state.inbox.drainInto(got)
    if got.len == 0: sleep 1
    for m in got.mitems:
      if m.kind in {mkRecordsState, mkRecordsLookedUp, mkRecordsWritten, mkRecordsChanged,
          mkRecordsPage, mkRecordsPlan, mkRecordsDone}:
        state.takeRecords(move m)
      else: state.heldMail.add move m
  result = state.unwritten

proc sayUnwritten(state: var AppState; names: seq[string]; whenWords: string;
    stderrToo: bool) =
  ## Says that the edits of `names` are not known to be written (`handOverRecords`).
  if names.len > 0:
    let text = "The edits of " & $names.len & (if names.len == 1: " file (" else: " files (") &
      names.join(", ") &
      ") were not confirmed written to what is remembered " & whenWords &
      ": they may be lost."
    state.log.add(sevWarning, "file memory", text)
    if stderrToo:
      try:
        stderr.writeLine "viewSEG: ", text
      except IOError:
        discard # no standard error: the log has it

func recordsQuiet*(state: AppState): bool =
  ## Whether every kept edit of a file open this run (and of a content parked) was handed to
  ## the store thread and its write answered, and no other request to it waits for its
  ## answer (tests).
  state.recRequests.len == 0 and state.unwritten.len == 0

proc sayProfileChange(state: var AppState; now: MonoTime; force: bool) =
  ## Tells the Messages window, once and in words, what changed in the project's
  ## vibrator QC profile since it was last said, when it has stayed as it is for
  ## `SaveDelay` (a drag or typing is one note, not one per step).
  if state.profileNoteAt == MonoTime(): return
  if not force and now - state.profileNoteAt < SaveDelay: return
  state.profileNoteAt = MonoTime()
  let words = changeWords(state.profileNoteBase, state.project.doc.vibProfile)
  if words.len > 0:
    state.log.add(sevInfo, "vibrator QC", "Vibrator QC profile: " & words.join(", ") &
      (if state.profileNoteFile.len > 0: " (from " & state.profileNoteFile & ")" else: ""))

proc persist*(state: var AppState; now = getMonoTime()) =
  ## (A project document refused as too large is not made again for the same revision.)
  ## Hands what is due to the disk thread: what was logged since the last
  ## call, and the settings and the arrangement once `SaveDelay` has passed
  ## since they last changed. Call it once per frame, after the frame's
  ## commands; it never waits.
  assertUiThread()
  state.persistAt = now
  state.sayProfileChange(now, force = false)
  state.writeLog()
  if state.savedRev != state.keptRev and now - state.changedAt >= SaveDelay and
      not state.saves[sdSettings].held(state.keptRev, now):
    state.saveSettings()
  if state.layoutSaved != state.layoutRev and now - state.layoutAt >= SaveDelay and
      not state.saves[sdLayout].held(state.layoutRev, now):
    state.saveArrangement()
  if state.project.docRev != state.project.savedRev and
      now - state.project.changedAt >= SaveDelay and
      state.project.refusedRev != state.project.docRev and
      not state.saves[sdProject].held(state.project.docRev, now):
    state.saveProject()

proc flushFiles*(state: var AppState) =
  ## Saves what is due now, without waiting for `SaveDelay`, and waits
  ## until the disk thread has written everything handed to it (tests).
  assertUiThread()
  state.sayProfileChange(getMonoTime(), force = true)
  state.writeLog()
  if state.savedRev != state.keptRev: state.saveSettings()
  if state.layoutSaved != state.layoutRev: state.saveArrangement()
  state.saveProject()
  state.storeEdits()
  state.disk.flush()

const
  QuitWait* = initDuration(milliseconds = 800)
    ## how long `shutdown` waits, at most, for the threads to end, and for
    ## any one write of the disk thread
  DiskQuitLimit* = initDuration(seconds = 5)
    ## how long `shutdown` waits, at most, for a disk thread that goes on
    ## writing (a slow disk, a loaded machine): the settings, the layout
  CloseWait* = initDuration(milliseconds = 200)
    ## and then for the files to be closed

proc keepForStragglers(state: var AppState) =
  ## A thread left running at the quit (held by a drive that does not
  ## answer, or a join's step of millions of traces) may still read an open
  ## file's map, a relation file or the survey a join applies: they stay, to
  ## the end of the process, instead of being released under it.
  for s in state.sessions: GC_ref(s)
  for p in state.closing: GC_ref(p.session)
  for c in state.checking: GC_ref(c.relations)
  for c in state.leftChecks: GC_ref(c.relations)
  for c in state.qcHeld: GC_ref(c.relations)
  for c in state.batchSurvey.held: GC_ref(c.geometry) # a batch write or a scan reads it
  for c in state.batchSurvey.left: GC_ref(c.geometry)
  for c in state.batchSurvey.pins: GC_ref(c.pin) # a scan fills its sink through its address
  for c in state.batchSurvey.pinsLeft: GC_ref(c.pin)
  if not state.batchSurvey.joined.isNil: GC_ref(state.batchSurvey.joined)
  if not state.joining.geometry.isNil: GC_ref(state.joining.geometry) # `joinApplyWork` reads it
  if not state.joining.relations.isNil: GC_ref(state.joining.relations)
  for r in state.joining.reused: GC_ref(r) # `joinReadWork` reads them
  if not state.project.geometry.isNil: GC_ref(state.project.geometry) # `planWork` reads it
  # A correlation writes through `addr hold.result` until its job returns.
  # Toggle off, a close and a second correlate retire the hold (`dropHold`);
  # only the quit frees `AppState` under a job that has not returned.
  if not state.correlate.isNil: GC_ref(state.correlate)
  for h in state.correlateRetired:
    if not h.isNil: GC_ref(h)

proc tellLateWarnings(state: var AppState; diskEnded: bool) =
  ## After the disk thread has stopped: what it posted since the last frame that is a warning
  ## (a save that failed at the quit) goes to the session log when it can still be written
  ## (the thread's own last write is done; not when it is held), and always to standard
  ## error, a line each, as the log has it. What else was posted goes back to the inbox. What
  ## the quit's hand-over of records held back (`heldMail`) comes first, in its order.
  var late = move state.heldMail
  var more: seq[Msg] = @[]
  state.inbox.drainInto(more)
  for m in more.mitems: late.add move m
  var told: seq[LogEntry] = @[]
  for m in late.mitems:
    if m.kind == mkLog and m.entry.source == "files" and m.entry.severity >= sevWarning:
      state.log.add(m.entry)
      told.add m.entry
    else:
      state.inbox.poster.post(move m)
  if told.len == 0: return
  state.logged = state.log.nextSerial # these are written here, not by the thread
  if diskEnded and state.logFile.len > 0:
    var f: File
    try:
      fs.createDir(state.logFile.parentDir)
      if fs.open(f, state.logFile, fmAppend):
        try:
          for e in told: f.write fileLine(e)
          fs.flushChecked(f, state.logFile)
        finally:
          fs.closeChecked(f, state.logFile)
    except IOError, OSError:
      discard # the disk that failed the save may fail this too: standard error has it
  for e in told:
    try:
      stderr.writeLine "viewSEG: ", e.text
    except IOError:
      discard # no standard error: the log has it

var releaseAsks*: proc (book: int) {.nimcall, raises: [].} = nil
  ## Drops the ask book of this number on quit. Set by `core/agentask`.

proc shutdown*(state: var AppState; wait = QuitWait; diskLimit = DiskQuitLimit;
    tick: proc () {.closure, raises: [].} = nil): bool {.discardable.} =
  ## Asks every thread to end at once (the panels' readers, the watch, the
  ## jobs: every job is cancelled), hands what is left to save to the disk
  ## thread (the settings and the layout before what waits there, then the
  ## documents of what is remembered and the session log), and waits for
  ## them all, together, at most `wait`; the disk thread, while it goes on
  ## writing, up to `diskLimit`, but no longer than `wait` for any one write;
  ## then `CloseWait` for the files to be closed (on the closer's thread):
  ## true when all ended. A thread held by a drive that does not answer is
  ## left to end on its own, with what it may read (`keepForStragglers`), so
  ## the quit never waits for a drive; what the disk thread did not write is
  ## said (the log, and standard error: the window is gone). `tick`, when
  ## given, is called about every 16 ms while the disk thread is waited for
  ## (the frontend draws). Destroying the state does this too.
  assertUiThread()
  if not releaseAsks.isNil and state.askBook != 0:
    releaseAsks(state.askBook)
    state.askBook = 0
  state.dropHeld(follow = false)
  state.analysisReader.askStop()
  state.spectrumReader.askStop()
  state.inspector.askStop()
  for r in state.readers: r.askStop()
  state.watch.askStop()
  state.jobs.askStop()
  # (also a save handed over whose outcome has not been taken in: it may have failed)
  if state.savedRev != state.keptRev or state.saves[sdSettings].inFlight:
    state.saveSettings(first = true)
  if state.layoutSaved != state.layoutRev or state.saves[sdLayout].inFlight:
    state.saveArrangement(first = true)
  state.saveProject(first = true, again = state.saves[sdProject].inFlight)
  # every edit handed to the store thread, and the answers of those in flight waited for (a
  # conflict merged): what is not confirmed written in `wait` is said, never written over
  state.sayUnwritten(state.handOverRecords(wait), "before the quit", stderrToo = true)
  for path in toSeq(state.treatJobs.keys): # a choice whose look-up had not ended
    let name = path.extractFilename
    state.log.add(sevWarning, name, "The choice for " & name & " is kept for this session " &
      "only: viewSEG quit before its look-up ended.")
  state.treatJobs.clear()
  state.writeLog()
  state.disk.askStop()
  let deadline = getMonoTime() + wait
  result = true
  for r in state.readers:
    if not r.stop(deadline): result = false
  if not state.inspector.stop(deadline): result = false
  for x in state.leftInspectors:
    if not x.stop(deadline): result = false
  if not state.spectrumReader.stop(deadline): result = false
  for x in state.leftSpectrumReaders:
    if not x.stop(deadline): result = false
  if not state.analysisReader.stop(deadline): result = false
  for x in state.leftAnalysisReaders:
    if not x.stop(deadline): result = false
  state.watch.stop(deadline)
  if not state.jobs.stop(deadline): result = false
  # The store thread: what it was handed is committed before it stops (a commit takes
  # milliseconds), but a disk that does not answer must not hold the quit.
  if not state.records.isNone and not state.records.stop(getMonoTime() + max(wait,
      StoreStopWait)):
    result = false
    let held = state.records.stuckOn
    let text = "Quit without waiting longer for the records database (" & state.recordsPath &
      "): the edits handed to it may not all be written" & (if held.len > 0: " (it was on " &
      held & ")" else: "") & "."
    state.log.add(sevWarning, "files", text)
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard # no standard error: the log has it
  # The disk thread: as long as it goes on writing (what the user set must
  # not be lost to a slow disk or a loaded machine), but not on a write a
  # drive does not answer.
  let began = deadline - wait
  if state.project.lock.locked: fs.unlock(state.project.lock) # (the quit lets it go anyway)
  let diskEnded = state.disk.stop(began + diskLimit, stuckAfter = wait, tick = tick)
  if not diskEnded:
    result = false
    let held = state.disk.stuckOn
    let why = if getMonoTime() >= began + diskLimit:
                "the disk had not finished in " & $diskLimit.inSeconds & " s"
              else: "the drive did not answer for " & $wait.inMilliseconds & " ms"
    let text = "Quit without waiting longer: " & why & (if held.len > 0: "; not written: " &
      held else: "") & "."
    state.log.add(sevWarning, "files", text)
    try:
      stderr.writeLine "viewSEG: ", text
    except IOError:
      discard # no standard error: the log has it
  state.tellLateWarnings(diskEnded)
  # A reader left earlier to end on its own (stuck in a drive: Retry, Stop,
  # another file) is none of `readers`, and an abandoned job's work may have
  # ended its job: what they read is still held (their holds).
  if state.jobs.holdsLeft > 0: result = false
  # The files are closed on the closer's thread (a share may hold a close),
  # unless a thread left may still read them.
  if not result: state.keepForStragglers()
  else:
    var open = move state.sessions
    for s in open.mitems: state.release(move s)
    var closing = move state.closing
    for p in closing.mitems: state.release(move p.session)
  state.release(move state.prepared.session)
  if not state.closer.stop(getMonoTime() + CloseWait): result = false

# --------------------------------------------------------------- reading --

func log*(state: AppState): lent MessageLog {.inline.} =
  ## The message log.
  state.log

func selection*(state: AppState): lent Selection {.inline.} =
  ## The trace under the cursor, the selected traces, the gather on show.
  state.selection

func compareA*(state: AppState): lent CompareSlot {.inline.} =
  ## Compare slot A. Its copy does not follow the plot or the file.
  state.compareA

func compareB*(state: AppState): lent CompareSlot {.inline.} =
  ## Compare slot B.
  state.compareB

func compareOptions*(state: AppState): lent CompareOptions {.inline.} =
  ## How the compare window aligns B and what it draws.
  state.compareOptions

func comparePicture*(state: AppState): lent ComparePicture {.inline.} =
  ## The curves and the table of the two slots, as last worked out.
  state.comparePicture

func compareOpen*(state: AppState): bool {.inline.} =
  ## Whether the compare window is open.
  state.compareOpen

func compareRevision*(state: AppState): int {.inline.} =
  ## Bumps when a new picture arrives. The one on screen stays until then.
  state.compareRevision

func compareChip*(state: AppState; which: CompareWhich): string =
  ## The chip of slot `which`: file, trace, time window, and B's alignment.
  let align = if which == cwB: state.comparePicture.alignNote else: ""
  chipText(if which == cwB: state.compareB else: state.compareA, which, align)

func compareLetters*(state: AppState; path: string; trace: int): string =
  ## "A", "B" or "AB" when a filled slot was fed by file-index `trace`
  ## (from 0) of `path`; "" otherwise.
  if path.len == 0: return ""
  if state.compareA.filled and state.compareA.path == path and
      state.compareA.trace == trace + 1:
    result.add "A"
  if state.compareB.filled and state.compareB.path == path and
      state.compareB.trace == trace + 1:
    result.add "B"

func compareBadge*(state: AppState; path: string): string =
  ## "A", "B" or "AB" when a filled slot was fed by the file at `path`.
  if path.len == 0: return ""
  if state.compareA.filled and state.compareA.path == path: result.add "A"
  if state.compareB.filled and state.compareB.path == path: result.add "B"

func compareWaiting*(state: AppState): bool {.inline.} =
  ## Whether a slot is still being copied.
  state.compareA.waiting or state.compareB.waiting

func spectra*(state: AppState): lent seq[SpectrumWindow] {.inline.} =
  ## The spectrum windows: the live panel first (id 0), then the FFT
  ## windows in the order opened.
  state.spectra

func findSpectrum*(state: AppState; id: int): int =
  ## The index in `spectra` of window `id`; -1 when there is none.
  for i, w in state.spectra:
    if w.id == id: return i
  -1

proc spectrumSamplesHeld*(state: AppState): int =
  ## The samples of traces the spectrum reader keeps at hand (none once no
  ## spectrum window needs them).
  state.spectrumReader.held

func spectraWaiting*(state: AppState): bool =
  ## Whether a spectrum window waits for its spectrum.
  for w in state.spectra:
    if w.waiting: return true
  false

func cachedTraceColumns*(state: AppState): int =
  ## Whole columns the trace table still holds, plus its order and catalogue.
  if state.inspector.isNil: 0 else: state.inspector.cachedColumns

func inspection*(state: AppState): lent Inspection {.inline.} =
  ## What the Headers window shows of the files' bytes: the traces its Trace
  ## tab is about, and the newest answer of its reader.
  state.inspect

func hoverNote*(state: AppState): lent string {.inline.} =
  ## Why the hover lights nothing up in the other view, in plain words, for
  ## the status bar: a trace with no place on the map, a point no trace of
  ## the open files was recorded at, a point whose traces are in other
  ## records. "" when the hover lights up what it should, or there is none.
  state.hoverNote

func tilesTaken*(state: AppState): int {.inline.} =
  ## How many tiles the panels have taken in since the start: each is a read
  ## (for tests: a hover reads nothing).
  int(state.nextTile) - 1

func panels*(state: AppState): lent seq[Panel] {.inline.} =
  ## The trace panels, `MainPanel` first.
  state.panels

func auxOpen*(state: AppState): bool {.inline.} =
  ## Whether the Aux window is open (`ckAuxWindow`).
  state.auxOpen

func auxIndex*(state: AppState): int =
  ## The index in `panels` of the Aux window's panel; -1 while it was never opened.
  result = -1
  for i, p in state.panels:
    if p.role == prAux: return i

func sessions*(state: AppState): lent seq[Session] {.inline.} =
  ## The open files, in the order they were opened.
  state.sessions

func jobs*(state: AppState): lent Jobs {.inline.} =
  ## The jobs, for the Jobs window and the status bar (`list`, `info`).
  state.jobs

func fileList*(state: AppState): lent FileList {.inline.} =
  ## The file list: the files of the folder (or the files) listed last, and
  ## the one the main panel shows.
  state.files

func survey*(state: AppState): lent Survey {.inline.} =
  ## The survey: the survey files loaded and the open files' positions.
  state.survey

func map*(state: AppState): lent MapState {.inline.} =
  ## The map's view, the views before it and its hidden layers.
  state.map

func surveyLoading*(state: AppState; path: string): bool =
  ## Whether survey file `path` (canonical) is being loaded, or opened by a
  ## job that may find it one.
  state.loading.anyIt(it.session == NoSession and it.path == path) or
    state.opening.anyIt(it.path == path and not it.unwanted)

func shownFile*(state: AppState; panelIndex: int): int =
  ## The index in `sessions` of the file `panels[panelIndex]` shows; -1 for
  ## none.
  template p: untyped = state.panels[panelIndex]
  result = -1
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    for i, s in state.sessions:
      if s.id == p.layers[0].source.file: return i

const
  CutNeedFile* = "Show a seismic file first: it is the recording that is sliced."
  CutNeedLog* = "Load a shot log first (Project > Import shot log): its times are where " &
    "the recording is sliced."
  CutNeedBoth* = "Show a seismic file and load a shot log first."
  CutRunning* = "A slice is already running."
  CutDerived* = "The window shows a correlated view: show the file itself to slice it."
  CutSignature* = "A signature file is not a recording that can be sliced."
  CutGathered* = "The window shows a receiver gather, made in memory: show a file to slice it."
  GatherReadOnly* = "a receiver gather is for looking at: it is read-only, so its traces are " &
    "not edited (show the file itself to edit it)"
  GatherNoReopen* = "a receiver gather is made in memory: it is no file, so it has no " &
    "options to reopen it with"
  GatherRunning* = "a receiver gather is already being collected"
  GatherNoSensor* = "a component number names no sensor without the trace it is from: name " &
    "the sensor in gatherKind (hydrophone, vertical, inline or crossline), or ask for any " &
    "component (-1)"
  GatherSurveyLoading* = "the survey is still loading: ask for the receiver gather again " &
    "when it is on the map"
  GatherSurveyUpdating* = "the survey is being copied into the project: ask for the " &
    "receiver gather again when it is done"
  GatherNoFiles* = "no seismic file is listed in the Files window, so there is nothing to " &
    "gather from"

func notices*(state: AppState): lent seq[Notice] {.inline.} =
  ## The newest notices, oldest first: what background jobs had to say
  ## when they ended. Each has its own `serial`.
  state.notices

func project*(state: AppState): lent ProjectState {.inline.} =
  ## The project open; `dir` "" for none.
  state.project

func projectSurvey*(state: AppState): ptr SurveyGeometry =
  ## The project's survey as its joins read it, or nil when the project has
  ## none that can be matched (no project, none made yet, or it failed to be
  ## restored). The state keeps it alive; a job that reads it must end first
  ## when the project closes.
  if state.project.dir.len > 0 and state.project.doc.hasSurvey and
      state.project.survey != srFailed and not state.project.geometry.isNil:
    cast[ptr SurveyGeometry](state.project.geometry)
  else: nil

func projectSurveyLoading*(state: AppState): bool =
  ## Whether the project has a survey that is not ready to be joined yet.
  state.project.dir.len > 0 and state.project.doc.hasSurvey and
    state.project.survey != srFailed and state.project.geometry.isNil

func projectTableOnly*(state: AppState): bool =
  ## Whether the project's survey is CSV tables only, which a file joins with
  ## the table alone (`applyGeometry`), as the session decides it.
  state.project.doc.survey.len > 0 and state.project.doc.survey.allIt(it.kind == jkCsv)

proc holdGeometry*(state: AppState; job: JobId; geometry: ref SurveyGeometry) =
  ## Keeps `geometry` alive until `job` has ended, whatever the state does with its own
  ## `ref` meanwhile (a layer unloaded, a survey cleared): a job given its address reads it in
  ## place, and so shares no `ref` with this thread. Released here when the job is seen
  ## finished or cancelled, and, for one abandoned, when its work is back (`Jobs.workingOn`);
  ## at the quit, kept to the end of the process. Nil holds nothing.
  assertUiThread()
  if job != NoJob and not geometry.isNil:
    state.batchSurvey.held.add (job, geometry)

proc holdRef*(state: AppState; job: JobId; pin: RootRef) =
  ## Keeps `pin` alive until `job` has ended, as `holdGeometry` keeps a geometry: a job given
  ## its address (a window's sink, which the job fills, or its note) shares no `ref` with this
  ## thread, so the window may let go of its own meanwhile (a cancel, a new answer asked for).
  ## Released when the job is seen finished or cancelled, and, for one abandoned, when its
  ## work is back (`Jobs.workingOn`); at the quit, kept to the end of the process. Nil holds
  ## nothing.
  assertUiThread()
  if job != NoJob and not pin.isNil:
    state.batchSurvey.pins.add (job, pin)

proc keepJoin*(state: AppState; joined: RootRef) =
  ## Keeps `joined` (what the trace quality scans join, made from the survey as it is now) for
  ## the next scan, which is given it again (`keptJoin`); let go of when the survey changes.
  assertUiThread()
  state.batchSurvey.joined = joined
  state.batchSurvey.joinedFrom.setLen 0
  for i in 0 ..< state.survey.layers.len:
    if state.survey.layers[i].origin == loSurveyFile:
      state.batchSurvey.joinedFrom.add int(state.survey.layers[i].id)

func surveyFilesAre(s: Survey; ids: openArray[int]): bool =
  ## Whether the survey files' layers of `s` are those of `ids`, in order.
  var k = 0
  for i in 0 ..< s.layers.len:
    if s.layers[i].origin == loSurveyFile:
      if k >= ids.len or int(s.layers[i].id) != ids[k]: return false
      inc k
  k == ids.len

func keptJoin*(state: AppState): RootRef {.inline.} =
  ## What `keepJoin` kept; nil for none.
  state.batchSurvey.joined

proc holdSurvey*(state: AppState; job: JobId) =
  ## Keeps the project's survey (the one `projectSurvey` gave when `job` was
  ## submitted, in the same frame) alive until `job` has ended, whatever the
  ## project does meanwhile: a close, a clear, an update or a new import
  ## frees the state's own copy. Released when the job is seen finished or
  ## cancelled, and, for one abandoned, when its work is back.
  state.holdGeometry(job, state.project.geometry)

func inProject*(state: AppState): bool {.inline.} =
  ## Whether a project is open.
  state.project.dir.len > 0

func amplitudeInEffect*(state: AppState): AmplitudeParams =
  ## The amplitude limits a reader uses: the project's when one is open and that
  ## part was set, else the library's.
  amplitudeOf(state.inProject, state.project.doc.qcLimits)

func noiseInEffect*(state: AppState): NoiseSettings =
  ## The noise exclusion a reader uses: the project's when one is open and that
  ## part was set, else the settings as they are now.
  noiseOf(state.inProject, state.project.doc.qcLimits, state.settings.noise)

func positionToleranceSetting*(state: AppState): float64 =
  ## The position-tolerance setting a reader uses: the project's when one is open
  ## and that part was set, else the settings'. 0 is the filter's built-in default.
  toleranceOf(state.inProject, state.project.doc.qcLimits, state.settings.map.positionTolerance)

proc databaseBackupLine*(state: AppState): string =
  ## The Project window's one quiet line about the folder's records copy: its date and
  ## time (the file's last change, in local time) or "none". "" with no project. It reads
  ## the look the disk thread posted and does not stat the file.
  if not state.inProject: return ""
  result = "Database backup: " & (case state.folderCopyState
    of "yes": state.folderCopyAt
    of "no": "none"
    of "silent": "not answering"
    else: "checking")

func projectDir*(state: AppState): string {.inline.} =
  ## The open project's folder, or "" when none is open.
  state.project.dir

func shotLogCount*(state: AppState): int {.inline.} =
  ## How many shot logs are loaded.
  state.shotLogs.len

func shotLogsHeld*(state: AppState): int =
  ## How many shot logs Clear shot log would take away: those loaded, or, in a project,
  ## the entries its document names, when there are more (a copy that could not be read
  ## is an entry with no log).
  result = state.shotLogs.len
  if state.inProject: result = max(result, state.project.doc.shotLogs.len)

func shotLogsRevision*(state: AppState): int {.inline.} =
  ## Bumps when a shot log is added, removed, or its view changes.
  state.shotLogsRev

func findTrace*(state: AppState; trace: int): int {.raises: [].}

proc sameDisk(s: Session; path: string): bool {.inline.} =
  ## Whether `s` is the file at `path`. Does not build a new path string.
  if s.origin.len > 0: s.origin == path else: s.path == path

proc followStamp(state: AppState): tuple[hover, hoverSession, hoverKeys, chosenSession,
    chosenKeys, filesRev, sessions: int] {.raises: [].} =
  result.hover = state.selection.hover
  result.hoverSession = -1
  result.chosenSession = -1
  if result.hover >= 0:
    let i = state.findTrace(result.hover)
    if i >= 0:
      result.hoverSession = int(state.sessions[i].id)
      result.hoverKeys = state.sessions[i].keysRevision
  if state.files.chosen.len > 0:
    for i in 0 ..< state.sessions.len:
      let hit = sameDisk(state.sessions[i], state.files.chosen)
      if hit:
        result.chosenSession = int(state.sessions[i].id)
        result.chosenKeys = state.sessions[i].keysRevision
        break
  result.filesRev = state.fileList.revision
  result.sessions = state.sessions.len

proc pointerQuery(state: AppState; trace: int; q: var ShotQuery): bool =
  ## Trace `trace`, when it is a trace of an open seismic file.
  if trace < 0: return false
  let i = state.findTrace(trace)
  if i < 0: return false
  let s = state.sessions[i]
  if s.isSignature: return false
  q = traceQuery(s.file, trace - s.base)
  true

proc signatureQueryOf(state: AppState; q: var ShotQuery): bool =
  ## The selected signature, from the open session when it has one, else the list.
  let chosen = state.files.chosen
  if chosen.len == 0: return false
  for s in state.sessions:
    if s.isSignature and sameDisk(s, chosen):
      let facts = s.signature
      q = signatureQuery(facts.info, facts.pairTriggerNs, facts.pairFileNumber)
      return true
  let at = state.files.find(chosen)
  if at < 0: return false
  let e = state.files.entries[at]
  if e.kind notin SignatureFileKinds: return false
  if e.sweep.triggerNs == 0 and e.sweep.problem.len > 0: return false
  var pairNs = 0'i64
  var pairFile = -1'i64
  if e.kind == fkVib:
    let partner = state.files.pairs.getOrDefault(chosen)
    let p = if partner.len == 0: -1 else: state.files.find(partner)
    if p >= 0:
      pairNs = state.files.entries[p].sweep.triggerNs
      pairFile = state.files.entries[p].sweep.fileNumber
  q = signatureQuery(e.sweep, pairNs, pairFile)
  true

proc fileQueryOf(state: AppState; q: var ShotQuery): bool =
  ## The selected file's first trace, when that file is open and not a signature.
  let chosen = state.files.chosen
  if chosen.len == 0: return false
  for s in state.sessions:
    if not s.isSignature and s.len > 0 and sameDisk(s, chosen):
      q = traceQuery(s.file, 0)
      return true
  false

proc shownId(state: AppState): int =
  ## The id of the file the main panel shows, or 0 when it shows none.
  result = 0
  var k = -1
  for i in 0 ..< state.panels.len:
    if state.panels[i].id == MainPanel:
      k = i
      break
  if k < 0: return
  let i = state.shownFile(k)
  if i < 0: return
  result = int(state.sessions[i].id)

proc seismicTrace(state: AppState; trace: int): bool =
  ## Whether `trace` is a trace of an open seismic file.
  if trace < 0: return false
  let i = state.findTrace(trace)
  if i < 0: return false
  not state.sessions[i].isSignature

proc followedTrace(state: var AppState): int =
  ## The seismic trace under the pointer, or the last one hovered while the
  ## file on show is unchanged and that trace is still open. -1 when none has
  ## been hovered since this file was shown.
  let shown = state.shownId()
  if shown == 0 or shown != state.followShown:
    state.followTrace = -1
    state.followShown = shown
  let hover = state.selection.hover
  if hover >= 0:
    if state.seismicTrace(hover):
      state.followTrace = hover
      state.followShown = shown
      return hover
    state.followTrace = -1
    return -1
  if state.seismicTrace(state.followTrace): return state.followTrace
  state.followTrace = -1
  -1

proc followAnswer*(state: var AppState; logIndex: int): ShotFollowAnswer {.raises: [].} =
  ## The shot loaded log `logIndex` follows: the trace under the pointer, or
  ## the last one hovered while this file is still on show, then the selected
  ## signature, then the selected open file. Leaving the plot does not jump
  ## until the shown file changes, that file is closed, or another trace is
  ## hovered. An index that is not a loaded log is none and does not change
  ## another log's answer. Nothing is moved or scrolled.
  ## No allocation when the pointer, the chosen file and that log are unchanged.
  if logIndex < 0 or logIndex >= state.shotLogs.len:
    return ShotFollowAnswer(source: sfNone, match: noMatch(), logId: -1)
  let id = state.shotLogs[logIndex].id
  let logRev = state.shotLogs[logIndex].revision
  let trace = state.followedTrace()
  var stamp = followStamp(state)
  stamp.hover = trace
  if trace >= 0:
    let i = state.findTrace(trace)
    if i >= 0:
      stamp.hoverSession = int(state.sessions[i].id)
      stamp.hoverKeys = state.sessions[i].keysRevision
    else:
      stamp.hoverSession = -1
      stamp.hoverKeys = 0
  else:
    stamp.hoverSession = -1
    stamp.hoverKeys = 0
  if state.follow.unchanged(id, logRev, stamp.hover, stamp.hoverSession, stamp.hoverKeys,
      stamp.chosenSession, stamp.chosenKeys, stamp.filesRev, stamp.sessions):
    return state.follow.lastAnswer(id)
  let none = noMatch()
  template put(source: ShotFollowSource; matched: ShotMatch): ShotFollowAnswer =
    state.follow.publish(id, logRev, source, matched, stamp.hover, stamp.hoverSession,
      stamp.hoverKeys, stamp.chosenSession, stamp.chosenKeys, stamp.filesRev, stamp.sessions)
  let index = state.follow.indexOf(id)
  if index == nil: return put(sfNone, none)
  var q = ShotQuery()
  if pointerQuery(state, trace, q): return put(sfPointer, matched(index, q))
  if signatureQueryOf(state, q): return put(sfSignature, matched(index, q))
  if fileQueryOf(state, q): return put(sfFile, matched(index, q))
  put(sfNone, none)

func shotView*(state: AppState; i: int): lent ShotView =
  ## The typed rows of loaded shot log `i`, without copying them.
  state.shotLogs[i].view

func shotRevision*(state: AppState; i: int): int {.inline.} =
  ## The revision of loaded shot log `i`.
  state.shotLogs[i].revision

func shotLogName*(state: AppState; i: int): string {.inline.} =
  ## The short name of loaded shot log `i`.
  state.shotLogs[i].name

func shotLogStored*(state: AppState; i: int): string {.inline.} =
  ## The copy's file name under `shotlogs/`, or "" when it is not stored.
  state.shotLogs[i].stored

func shotLogSource*(state: AppState; i: int): string {.inline.} =
  ## The file loaded shot log `i` was read from.
  state.shotLogs[i].source

func shotLogId*(state: AppState; i: int): int =
  ## The id of loaded shot log `i`, or -1 when `i` is not a loaded log.
  if i < 0 or i >= state.shotLogs.len: -1 else: state.shotLogs[i].id

func shotLogBusy*(state: AppState; i: int): bool =
  ## Whether a job is reading loaded shot log `i`.
  if i < 0 or i >= state.shotLogs.len: false else: state.shotLogs[i].busy

func shotLogWidth*(state: AppState; i: int): int =
  ## Columns of loaded shot log `i`, or 0 when it has no text yet.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: 0
  else: state.shotLogs[i].log.width

proc shotLogColumn*(state: AppState; i, col: int): string =
  ## The header name of column `col` of loaded shot log `i`, fitted to the
  ## columns ("Column N" where it could not be), or "".
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: ""
  else: state.shotLogs[i].log.columnName(col)

proc shotLogGuess*(state: AppState; i: int): ShotLogMap =
  ## A map guessed from loaded shot log `i`'s text. The text is not copied.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: initShotLogMap()
  else: guessMap(state.shotLogs[i].log.text)

proc shotLogTimeNote*(state: AppState; i: int; map: ShotLogMap): string =
  ## What the Columns dialog says about the time of `map` on loaded shot log
  ## `i` (`timeNote`); "" when there is nothing to say.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: ""
  else: timeNote(state.shotLogs[i].log, map)

proc shotLogEpochPreset*(state: AppState; i: int; map: ShotLogMap; col: int): string =
  ## The pattern the Columns dialog starts a column with when it is chosen as Time (UTC)
  ## on loaded shot log `i` (`epochPreset`); "" for none.
  if i < 0 or i >= state.shotLogs.len: ""
  else: epochPreset(state.shotLogs[i].log, map, col)

proc shotLogNames*(state: AppState; i: int; map: ShotLogMap; count: int): seq[string] =
  ## The names of the first `count` columns of loaded shot log `i` as `map`
  ## gives them (`columnNames`).
  if i < 0 or i >= state.shotLogs.len: newSeq[string](count)
  else: columnNames(state.shotLogs[i].log, map, count)

proc findShotLog*(state: AppState; id: int): int =
  ## The index of the loaded shot log with `id`, or -1.
  result = -1
  for i, s in state.shotLogs:
    if s.id == id: return i

func shotLogReading*(state: AppState): bool =
  ## An import or a load is under way and has not joined the loaded logs yet.
  for w in state.shotWork:
    if w.kind in {sjImport, sjLoad}: return true
  false

func shotLogMap*(state: AppState; i: int): ShotLogMap {.inline.} =
  ## The map loaded shot log `i` was parsed with.
  state.shotLogs[i].map

func shotLayout*(state: AppState; i: int): ShotLayout =
  ## How loaded shot log `i`'s grid is laid out (the default when it was never changed).
  if i < 0 or i >= state.shotLogs.len: ShotLayout() else: state.shotLogs[i].layout

proc shotLogKeys*(state: AppState; i: int): seq[string] =
  ## The names a layout keeps loaded shot log `i`'s columns under (`columnKey`).
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: return
  let log = state.shotLogs[i].log
  for c in 0 ..< log.width: result.add columnKey(log.columnName(c), c)

proc shotSortStep*(state: AppState; i: int; sort: SortBuild; batch: int): bool =
  ## Reads `batch` more rows into `sort` (made for loaded shot log `i`); true once it is done.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: return true
  let loaded = state.shotLogs[i]
  sort.advance(loaded.log, loaded.view, loaded.map, batch)

proc shotCell*(state: AppState; i, row, col: int): string =
  ## One cell of loaded shot log `i`, as a grid shows it.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: return ""
  state.shotLogs[i].log.cell(row, col)

proc shotFileCell*(state: AppState; i, row, col: int): string =
  ## The cell as the file has it, ignoring an overlay.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: return ""
  state.shotLogs[i].log.fileCell(row, col)

proc shotCellDiffers*(state: AppState; i, row, col: int): bool =
  ## Whether the cell the grid shows is not the file's own text.
  if i < 0 or i >= state.shotLogs.len or state.shotLogs[i].log == nil: return false
  state.shotLogs[i].log.cellDiffers(row, col)

func shotUndoCount*(state: AppState; i: int): int =
  ## Cell edits that can be undone on loaded shot log `i`.
  if i < 0 or i >= state.shotLogs.len: 0 else: state.shotLogs[i].undo.len

func shotRedoCount*(state: AppState; i: int): int =
  ## Cell edits that can be redone on loaded shot log `i`.
  if i < 0 or i >= state.shotLogs.len: 0 else: state.shotLogs[i].redo.len

func projectOpening*(state: AppState): string =
  ## The project folder being opened (or made); "" for none.
  if state.project.job != NoJob: state.project.jobDir else: ""

func joins*(state: AppState): lent seq[Joined] {.inline.} =
  ## The open files joined with survey files, and how.
  state.joins

type
  SurveyStatus* = enum
    ## What the project's survey did for a trace, when its file is matched.
    ssUnmatched = "none"
      ## no match covers it, or the survey changed some of its keys (the
      ## "From the survey" rows show those)
    ssAgrees = "agrees" ## its stations are in the survey and its headers already agree
    ssAux = "auxiliary" ## an auxiliary trace: the survey leaves it alone
    ssNotIn = "notInSurvey" ## its source or receiver is not in the survey

func joinedOf*(state: AppState; session: SessionId): int =
  ## The index in `joins` of open file `session`'s join; -1 when it is not
  ## joined.
  for i in 0 ..< state.joins.len:
    if state.joins[i].session == session: return i
  -1

func geometryUnitsOf*(state: AppState; i: int): GeometryUnits =
  ## Whether the offsets and the coordinates of open file `sessions[i]` are lengths of one
  ## unit, so its geometry can be checked (`core/geometryqc`): the units its join confirmed
  ## (the survey's when the join replaced the coordinates and the offsets with them),
  ## else those its headers give (as an analysis reads them). The offsets keep their own
  ## unit, the header's measurement system, unless the join replaced them.
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  if joined >= 0 and state.joins[joined].units.file != suNotGiven:
    template units: untyped = state.joins[joined].units
    if state.joins[joined].plan.replace:
      let u = if units.survey in {suMetres, suFeet, suUsFeet}: units.survey else: units.file
      geometryUnits(u, u)
    else: geometryUnits(units.file, offsetUnitOf(s.crs))
  else: geometryUnits(headerUnitOf(s.crs), offsetUnitOf(s.crs))

func offsetUnitInForce*(state: AppState; i: int): SurveyUnit =
  ## The unit of the offsets of open file `sessions[i]` as its keys hold them: the file's own
  ## (its header's measurement system), or the survey's (else the import's) when the join
  ## replaced the offsets with ones from the survey's positions.
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  if joined >= 0 and state.joins[joined].units.file != suNotGiven and
      state.joins[joined].plan.replace:
    template units: untyped = state.joins[joined].units
    result = if units.survey in {suMetres, suFeet, suUsFeet}: units.survey else: units.file
  else: result = offsetUnitOf(s.crs)

func stationsOf(state: AppState; i: int): ref SurveyGeometry =
  ## The stations open file `sessions[i]` is joined with: its join's, else the project's
  ## survey; nil when none.
  let joined = state.joinedOf(state.sessions[i].id)
  if joined >= 0 and not state.joins[joined].geometry.isNil: state.joins[joined].geometry
  elif joined >= 0 or state.project.dir.len > 0: state.project.geometry
  else: nil

func geometryAskOf(state: AppState; i: int; filters: set[MapFilter];
    stations: ref SurveyGeometry; surveyUnit: SurveyUnit): GeometryAsk =
  ## What the position filter of open file `sessions[i]` is given: its units, the stations it
  ## was joined with (`stations`, from `stationsOf`), the survey's unit (its join's, else
  ## `surveyUnit`, the map's), the position tolerance in it, the station moves, and whether
  ## its own header positions are to be read (the filter is on).
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  let units = state.geometryUnitsOf(i)
  let position = mfPositionOff in filters
  var unit = if joined >= 0: state.joins[joined].units.survey else: suNotGiven
  if unit == suNotGiven: unit = surveyUnit
  if unit == suNotGiven: unit = units.unit
  result = GeometryAsk(units: units, unit: unit,
    survey: (if stations.isNil: nil else: addr stations[]),
    projectSurvey: joined < 0 and not stations.isNil,
    tolerance: positionTolerance(state.positionToleranceSetting, unit), own: position)
  if position: result.moves = state.stationMoves

func ownHeadersAt(state: AppState; session: SessionId; traces: Slice[int]): int =
  ## Where the own header positions of record `traces` of open file `session` are kept in
  ## `ownHeaders`, read with the vendor maps in force; -1 when nowhere.
  result = -1
  for k, e in state.ownHeaders:
    if e.session == session and e.traces == traces and e.own.vendors == state.vendor.gen:
      return k

func bytesOf(own: OwnHeaders): int = own.rows.len * sizeof(OwnHeader)

proc keepOwnHeaders(state: var AppState; session: SessionId; traces: Slice[int];
    read: sink OwnHeaders) =
  ## Keeps the own header positions a record job read of record `traces` of open file
  ## `session`; the oldest records go once all of them pass `MaxOwnHeaderBytes`. A read that
  ## failed is not kept, whatever the reason (no index for the file: one may be made later), so
  ## the next job tries again; nor is one made with vendor maps no longer in force.
  if not state.sessions.anyIt(it.id == session): return # (closed meanwhile)
  if read.rows.len != traces.len or read.vendors != state.vendor.gen: return
  let k = state.ownHeadersAt(session, traces)
  if k >= 0: state.ownHeaders.delete(k)
  state.ownHeaders.add (session, traces, OwnHeaders(rows: move read.rows, vendors: read.vendors))
  var total = 0
  for e in state.ownHeaders: total += bytesOf(e.own)
  while total > MaxOwnHeaderBytes and state.ownHeaders.len > 1:
    total -= bytesOf(state.ownHeaders[0].own)
    state.ownHeaders.delete(0)

func spreads*(state: AppState): lent Spreads {.inline.} =
  ## The relation records made for the map's planned spreads, and what was
  ## made in words (`core/spread`).
  state.spreads

func shots*(state: AppState): lent ShotIndex {.inline.} =
  ## The shots of the folder listed: each listed file's records, matched to
  ## the survey files' sources (`core/shots`).
  state.shots

func recordQc*(state: AppState): lent RecordQc {.inline.} =
  ## What the map's filters found in the record shown, as its job read it
  ## (`core/recordqc`); `filterHits` gives every filter.
  state.recordQc

func firstBreaks*(state: AppState): lent seq[FirstBreaks] {.inline.} =
  ## The first-break overlay's results (`core/firstbreaks`), oldest first.
  state.breaks

func breaksOn*(state: AppState; id: PanelId): bool =
  ## Whether panel `id` has the first-break overlay on.
  for p in state.panels:
    if p.id == id: return p.layers.len > 0 and p.layers[0].display.firstBreaks

func panelGuide(state: AppState; k: int): BreakModel =
  ## The model the picks of record panel `panels[k]`'s overlay are to be guided by: its given
  ## model, or `BreakModel()` (the record's fit).
  let m = state.panels[k].layers[0].display.breakModel.bounded
  if m.given: m else: BreakModel()

func guidedIndex(state: AppState; k: int): tuple[exact, other: int] =
  ## The results in `firstBreaks` of the record panel `panels[k]` shows: the newest of its own
  ## guide (`exact`) and the newest done one of another (`other`); -1 for none.
  result = (-1, -1)
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return
  let src = state.panels[k].layers[0].source
  if src.kind != lsRecord: return
  let guide = state.panelGuide(k)
  let pick = state.panels[k].layers[0].display.breakPickOn
  for i in countdown(state.breaks.high, 0):
    template b: untyped = state.breaks[i]
    if b.key.file == src.file and b.key.gather == src.gather and b.key.pick == pick:
      if b.key.guide == guide:
        if result.exact < 0: result.exact = i
      elif b.state == bkDone and result.other < 0: result.other = i

func breaksIndex*(state: AppState; k: int): int =
  ## The index in `firstBreaks` of the result the record panel `panels[k]` shows; -1 when it
  ## has none (neither the overlay nor the scope "each trace, around the first break" asked
  ## for one, or no record is shown). That of its own guide when it is
  ## done; while that is being made, or when it failed, a done one of another guide, if any
  ## (`shownBreaks` says so: `FirstBreaks.guided`).
  let (exact, other) = state.guidedIndex(k)
  if exact >= 0 and (state.breaks[exact].state == bkDone or other < 0): exact
  else: other

func surveyHead*(state: AppState; path: string): int =
  ## The index in `heads` of what survey file `path`'s headers say (as
  ## `ckSurveyUnits` named it); -1 when it was never asked for.
  for i in 0 ..< state.heads.len:
    if state.heads[i].file.path == path: return i
  -1

func sigIndex(k: SignatureKind): int {.inline.} = (if k == sgVib: 1 else: 0)

func openChoiceOf*(state: AppState; path: string): OpenChoice =
  ## The options file `path` (canonical) opens with this run: those
  ## "Reopen with options" gave it, else (for a signature file) those given for every file of
  ## its kind in the listing, else the defaults.
  if path in state.openChoices: return state.openChoices[path]
  let e = state.files.find(path)
  if e >= 0 and state.files.entries[e].kind in SignatureFileKinds:
    result.signature = state.sigChoices[sigIndex(state.files.entries[e].kind.sweepKindOf)]

func hasPrepared*(state: AppState; path: string): bool =
  ## Whether the file `path` is prepared: decoded or opened in the background, not yet shown.
  not state.prepared.session.isNil and state.prepared.session.path == path

func partnerOf*(state: AppState; path: string): string =
  ## The other file of the sweep of signature file `path`: the list's pair, else what a search
  ## found; "" when none is known.
  result = state.files.pairs.getOrDefault(path)
  if result.len == 0 and path in state.pairAnswers: result = state.pairAnswers[path].partner

func pairArgOf(state: AppState; path: string): SignaturePair =
  ## The `.dat` of the sweep of `.vib` `path` as an open job is given it; none for any other file
  ## or when no `.dat` is known.
  let e = state.files.find(path)
  var vib = e >= 0 and state.files.entries[e].kind == fkVib
  if not vib and path in state.pairAnswers: vib = state.pairAnswers[path].info.kind == sgDat
  let partner = if vib: state.partnerOf(path) else: ""
  if partner.len > 0:
    var info = SweepInfo()
    let d = state.files.find(partner)
    if d >= 0 and state.files.entries[d].kind == fkDat: info = state.files.entries[d].sweep
    elif path in state.pairAnswers and state.pairAnswers[path].info.kind == sgDat:
      info = state.pairAnswers[path].info
    if info.kind == sgDat and info.problem.len == 0:
      result = SignaturePair(path: partner, triggerNs: info.triggerNs,
        controller: info.controller, vibrator: info.vibrator,
        fileNumber: info.fileNumber, qc: info.qc)

func signatureKindOfPath(state: AppState; path: string): SignatureKind =
  ## Which signature file `path` is, as an open session or the file list knows it; `sgNone` when
  ## it is neither (a file opened alone and not listed is told by its open).
  for s in state.sessions:
    if s.path == path: return s.signature.kind
  let e = state.files.find(path)
  if e >= 0: result = state.files.entries[e].kind.sweepKindOf

func pairText*(state: AppState; path: string): string =
  ## What the Summary's Pair line says of signature file `path`: its partner, "not found
  ## (looked ...)", or "not looked for yet". "" for a file that is not a signature file.
  let e = state.files.find(path)
  var kind = if e >= 0: state.files.entries[e].kind.sweepKindOf else: sgNone
  for s in state.sessions:
    if s.path == path and s.isSignature: kind = s.signature.kind
  let partner = state.partnerOf(path)
  if kind == sgNone and partner.len > 0:
    # (a file opened alone that another has replaced: its partner's kind says its own)
    let p = state.files.find(partner)
    let pk = if p >= 0: state.files.entries[p].kind.sweepKindOf
      elif path in state.pairAnswers: state.pairAnswers[path].info.kind else: sgNone
    kind = if pk == sgDat: sgVib elif pk == sgVib: sgDat else: sgNone
  if kind == sgNone: return ""
  let other = if kind == sgDat: ".vib" else: ".dat"
  if partner.len > 0:
    result = partner.extractFilename & " (the " & other & " of this sweep)"
  elif path in state.pairAnswers:
    result = "not found (" & state.pairAnswers[path].words & ")"
  elif path in state.files.pairNotes: result = state.files.pairNotes[path]
  else:
    result = "not looked for yet"

func unitChoices*(state: AppState): lent ImportUnits {.inline.} =
  ## The units the user chose by hand (`ckChooseUnit`): per survey (its
  ## files) and per seismic file; what the headers say never replaces them.
  state.unitChoices

func crsCatalog*(state: AppState): lent CrsCatalog {.inline.} =
  ## The coordinate systems the library lists, for the chooser: `catIdle` until
  ## `needCrsCatalog` asked, `catLoading` while the job reads them, then
  ## `catReady` with the rows or `catUnavailable` with the reason (`retry`: a later
  ## ask tries again).
  state.catalog

func crsChoices*(state: AppState): lent ImportCrs {.inline.} =
  ## The systems the user chose by hand for survey files (`ckChooseCrs`); what the headers
  ## say never replaces them.
  state.crsChoices

func mapCrs*(state: AppState): Option[CrsDef] =
  ## The coordinate system the map is in: the project's when a project is open (none when it
  ## names none), else the one chosen for this run; none when neither is set.
  if state.project.dir.len > 0: state.project.doc.crs
  else: state.runCrs

func heads*(state: AppState): lent seq[SurveyHead] {.inline.} =
  ## What survey files' headers say of their unit (`ckSurveyUnits`); `done`
  ## false while a file's job runs.
  state.heads

func underlays*(state: AppState): lent seq[UnderlayRow] {.inline.} =
  ## The pictures under the map, the top one first, with how each opened.
  state.underlays

func keptUnderlays*(state: AppState): seq[UnderlayEntry] =
  ## What a project keeps of the underlays. With a project open, that list. A writable
  ## project's list is the kept rows on the map, in that order; a session-only row is
  ## not in it. With none, the user's underlays in the session.
  if state.inProject: return state.project.doc.underlays
  for r in state.underlays:
    if not r.sessionOnly: result.add r.kept

func joinReport*(state: AppState): lent JoinReport {.inline.} =
  ## How the last join ended (its `serial` goes up with each).
  state.joinReport

func joinUnderWay*(state: AppState): tuple[job: JobId; step: JoinStep; session: SessionId] =
  ## The join under way: its job (`NoJob` for none), what it does, and the
  ## file it joins to.
  (state.joining.job, state.joining.step, state.joining.session)

func surveyInEffect*(state: AppState): bool =
  ## Whether a survey is imported: a file joined with one, a survey file on the
  ## map, one kept in the project open, or an import under way (Clear survey
  ## has something to take away).
  if state.joins.len > 0 or state.joining.job != NoJob or state.joining.loads.len > 0 or
      state.joining.waits or state.project.doc.hasSurvey or state.project.doc.hasImport:
    return true
  for i in 0 ..< state.survey.layers.len: # by index: `for l in` copies every layer
    if state.survey.layers[i].origin == loSurveyFile: return true

func importing*(state: AppState): bool {.inline.} =
  ## Whether a survey import is under way: its match, or the loads of its
  ## files onto the map.
  state.joining.job != NoJob or state.joining.loads.len > 0 or state.joining.waits

func indexCache*(state: AppState): lent string {.inline.} =
  ## The folder of parseSEG's index caches; "" for none.
  state.indexCache

func settings*(state: AppState): lent Settings {.inline.} =
  ## The settings in effect (`core/settings`): the user's, with what agents
  ## changed this session.
  state.settings

func stationMoves*(state: AppState): StationMoves =
  ## The station moves in effect: the session overlay when one is set, else
  ## the document. A copy: a conditional `lent` would borrow a temporary.
  if state.moveOverlay.on: state.moveOverlay.value
  else: state.project.doc.stationMoves

func traceRules*(state: AppState): TraceRules =
  ## The trace rules in effect: the session overlay when one is set, else
  ## the document. A copy: a conditional `lent` would borrow a temporary.
  if state.ruleOverlay.on: state.ruleOverlay.value
  else: state.project.doc.traceRules

func sensors*(state: AppState): SensorTable =
  ## The sensors in effect: the session overlay when one is set, else the document.
  if state.sensorOverlay.on: state.sensorOverlay.value
  else: state.project.doc.sensors

func outputPatternsInEffect*(state: AppState): seq[OutputPattern] =
  ## The name patterns in effect. A copy: a conditional `lent` would borrow a temporary.
  if state.patternOverlay.on: state.patternOverlay.value.items
  else: state.project.doc.outputPatterns

func outputPatternInEffect*(state: AppState): string =
  ## The name pattern chosen, in effect.
  if state.patternOverlay.on: state.patternOverlay.value.chosen
  else: state.project.doc.outputPattern

func outputTextsInEffect*(state: AppState): seq[OutputText] =
  ## The text header templates in effect. A copy.
  if state.textOverlay.on: state.textOverlay.value.items
  else: state.project.doc.outputTexts

func outputTextInEffect*(state: AppState): string =
  ## The text header template chosen, in effect.
  if state.textOverlay.on: state.textOverlay.value.chosen
  else: state.project.doc.outputText

func outputBinariesInEffect*(state: AppState): seq[OutputBinary] =
  ## The binary header sets in effect. A copy.
  if state.binaryOverlay.on: state.binaryOverlay.value.items
  else: state.project.doc.outputBinaries

func outputBinaryInEffect*(state: AppState): string =
  ## The binary header set chosen, in effect.
  if state.binaryOverlay.on: state.binaryOverlay.value.chosen
  else: state.project.doc.outputBinary

func hasVibProfileInEffect*(state: AppState): bool =
  ## Whether a vibrator QC profile is in effect: a session overlay, or the document's.
  state.vibProfileOverlay.on or (state.inProject and state.project.doc.hasVibProfile)

func vibProfileInEffect*(state: AppState): VibQcProfile =
  ## The vibrator QC profile in effect. A copy.
  if state.vibProfileOverlay.on: state.vibProfileOverlay.value
  elif state.inProject: state.project.doc.vibProfile
  else: VibQcProfile()

func vibWeightsInEffect*(state: AppState): VibJobWeights =
  ## The vibrator weights in effect. A copy.
  if state.vibWeightsOverlay.on: state.vibWeightsOverlay.value
  elif state.inProject: state.project.doc.vibJobWeights
  else: VibJobWeights()

proc takeNotKept*(state: var AppState): bool =
  ## Whether the command just applied was a keep or a write that was not
  ## copied into what a save writes. Clears the mark.
  result = state.notKept
  state.notKept = false

func keptSettings*(state: AppState): lent Settings {.inline.} =
  ## The settings as the user left them by hand: what is saved, and what
  ## the next run starts with (`keeps`).
  state.kept

func defaultSettings*(state: AppState): lent Settings {.inline.} =
  ## What a reset of the settings goes back to.
  state.defaults

func tiles*(state: AppState; panelIndex: int): lent seq[Tile] {.inline.} =
  ## The tiles kept for `panels[panelIndex]`, oldest first: draw them in
  ## that order. Each has its own `id`, never reused.
  state.tiles[panelIndex]

func sorting*(state: AppState; panelIndex: int): bool =
  ## Whether `panels[panelIndex]`'s traces were given a new order since it
  ## was shown and no tile in that order has come yet: the plot still shows
  ## the old order.
  template p: untyped = state.panels[panelIndex]
  template t: untyped = state.tiles[panelIndex]
  p.orderGen > p.sourceGen and (t.len == 0 or t[^1].request.gen < p.orderGen)

func findPanel*(state: AppState; id: PanelId): int =
  ## The index of panel `id` in `panels`; -1 when there is none.
  for i, p in state.panels:
    if p.id == id: return i
  -1

func cutMenuProblem*(state: AppState): string =
  ## Why Project > Slice by shot log cannot be opened, in a sentence; "" when it can. The
  ## window needs a shot log, not a file: the file is chosen in the window.
  if state.shotLogs.len == 0: CutNeedLog
  elif state.cutJob != NoJob: CutRunning
  else: ""

func cutProblem*(state: AppState): string =
  ## Why Project > Slice by shot log cannot start, in a sentence; "" when it can.
  let shown = state.shownFile(state.findPanel(MainPanel))
  let haveFile = shown >= 0
  let haveLog = state.shotLogs.len > 0
  if not haveFile and not haveLog: CutNeedBoth
  elif not haveFile: CutNeedFile
  elif not haveLog: CutNeedLog
  elif state.sessions[shown].gathered: CutGathered
  elif state.sessions[shown].derived: CutDerived
  elif state.sessions[shown].isSignature: CutSignature
  elif state.cutJob != NoJob: CutRunning
  else: ""

func spsRunning*(state: AppState): bool {.inline.} =
  ## Whether an SPS export of a shot log is under way.
  state.spsJob != NoJob

func spsOutcome*(state: AppState): string {.inline.} =
  ## The last SPS export's outcome in a few sentences; "" before any.
  state.spsOutcome

func spsOutcomeLog*(state: AppState): int {.inline.} =
  ## The id of the shot log the last export (or the one under way) was of; -1 before any.
  state.spsLogId

func oFileRunning*(state: AppState): bool {.inline.} =
  ## Whether the O file of an import is being made.
  state.autoJob != NoJob

func oFileOutcome*(state: AppState): string {.inline.} =
  ## The last O file's outcome in a few sentences; "" before any.
  state.oOutcome

func oFileWritten*(state: AppState): string {.inline.} =
  ## The file the last O file was written to; "" when it was kept in memory or none was made.
  state.oPath

func spsWritten*(state: AppState): string {.inline.} =
  ## The file the last SPS export wrote; "" when it wrote none.
  state.spsPath

func recordingFacts*(state: AppState): RecordingFacts {.inline.} =
  ## What the shown file is as a recording, once `watchRecording` has had it
  ## read; not `ready` before that.
  if state.recHave: state.recFacts.applied(state.treatInForce(state.recPath))
  else: RecordingFacts()

func recordingWhy*(state: AppState): string {.inline.} =
  ## Why the shown file has no ready facts once the job has ended: no live trace
  ## with a start time, or what failed; "" while it is read or when they are ready.
  if state.recHave: state.recWhy else: ""

func vendorFields*(state: AppState; session: SessionId): Option[VendorFieldList] =
  ## The vendor fields open file `session` has under the vendor maps in force, once
  ## `watchVendorFields` has had them listed; none before that (the menu says it is reading).
  for l in state.vfLists:
    if l.session == session and l.vendors == state.vendor.gen: return some(l)

func vendorFieldsBusy*(state: AppState): bool {.inline.} =
  ## The vendor fields of a shown file are being listed.
  state.vfJob != NoJob

func recordingBusy*(state: AppState): bool {.inline.} =
  ## The shown file is being read as a recording.
  state.recJob != NoJob

func cutRunning*(state: AppState): bool {.inline.} =
  ## Whether a slice by shot log is under way.
  state.cutJob != NoJob

func cutOutcome*(state: AppState): string {.inline.} =
  ## The last slice's outcome in a sentence; "" before any.
  state.cutOutcome

func cutWritten*(state: AppState): string {.inline.} =
  ## The file the last slice wrote; "" when it wrote none.
  state.cutPath

func windowTitle*(state: AppState; id: PanelId): string =
  ## The title of panel `id`'s window: what it shows, numbered from the
  ## second of a kind on ("Seismic", "Seismic 2", "Aux"; `panels`).
  let k = state.findPanel(id)
  if k < 0: "Seismic" else: windowTitle(state.panels, k)

proc watchLook*(state: AppState): Duration =
  ## How long the folder's watch took for its last look (it runs on its own
  ## thread); zero before the first.
  state.watch.lookTime

func reopening*(state: AppState; panel: PanelId): tuple[path: string; waiting: bool] =
  ## The file `panel` lets go of because another program changed it, and
  ## shows again: `waiting` until the file stops changing, then while it
  ## opens. ("", false) for none.
  for r in state.reopens:
    if r.panel == panel: return (r.path, true)
  let k = state.findPanel(panel)
  if k >= 0 and state.shownFile(k) < 0 and state.panels[k].layers.len > 0 and
      state.panels[k].layers[0].source.kind == lsRecord:
    for o in state.opening:
      if o.panel == panel and not o.unwanted: return (o.path, false)
  ("", false)

proc waiting*(state: AppState; panelIndex: int; now = fs.now()): Waiting =
  ## What `panels[panelIndex]` waits for that its drive does not answer: the
  ## open of the file it is to show, or its read, once either has been
  ## silent `StallAfter`; or why its file cannot be read now. None
  ## otherwise. Each frame: a few locks taken briefly.
  template p: untyped = state.panels[panelIndex]
  result = Waiting(job: NoJob)
  for o in state.opening:
    if not o.unwanted and (o.panel == p.id or (o.panel == NoPanel and p.id == MainPanel)):
      let info = state.jobs.info(o.job)
      if info.isSome:
        let silent = info.get.notAnsweringFor(now)
        if silent > initDuration():
          return Waiting(kind: wkOpening, path: o.path, silent: silent, job: o.job)
  let i = state.shownFile(panelIndex)
  if i < 0: return
  let silent = state.readers[panelIndex].silentFor(now)
  if silent >= StallAfter:
    return Waiting(kind: wkReading, path: state.sessions[i].path, silent: silent, job: NoJob)
  for u in state.unread:
    if u.panel == p.id:
      return Waiting(kind: wkUnreadable, path: state.sessions[i].path, job: NoJob, why: u.why,
        cause: u.cause)

func words*(w: Waiting): string =
  ## What the plot or the Files window says of `w`, in plain words; "" for
  ## none.
  let name = w.path.extractFilename
  let silent = "not answering for " & $max(1, w.silent.inSeconds) & " s"
  case w.kind
  of wkNone: ""
  of wkOpening: "Opening " & name & ": " & silent & " (its drive may be slow, or gone)."
  of wkReading: "Reading " & name & ": " & silent & " (its drive may be slow, or gone). " &
    "The plot shows what was read before."
  of wkUnreadable: w.why
  of wkListing: "Listing " & name & ": " & silent & " (its drive may be slow, or gone)."
  of wkWatching: name & ": " & silent & "; the list is as it was read last."
  of wkHeaders: "Reading " & name & " for the Headers window: " & silent & " (its drive may " &
    "be slow, or gone). The window shows what was read before; another file can be looked at " &
    "meanwhile."

proc headersWait*(state: AppState; now = fs.now()): Waiting =
  ## What the Headers window waits for that its drive does not answer: its
  ## reader's read of a file, once silent `StallAfter`. None otherwise.
  result = Waiting(job: NoJob)
  if not state.inspector.isNil:
    let silent = state.inspector.silentFor(now)
    if silent >= StallAfter:
      result = Waiting(kind: wkHeaders, path: state.inspector.readingPath, silent: silent,
        job: NoJob)

proc listingWait*(state: AppState; now = fs.now()): Waiting =
  ## What the file list waits for that its drive does not answer: the
  ## listing of the folder, or a look at it once listed. None otherwise.
  result = Waiting(job: NoJob)
  let title = if state.files.folder.len > 0: state.files.folder else: state.files.title
  if state.files.job != NoJob:
    let info = state.jobs.info(state.files.job)
    if info.isSome:
      let silent = info.get.notAnsweringFor(now)
      if silent > initDuration():
        return Waiting(kind: wkListing, path: title, silent: silent, job: state.files.job)
  let look = state.watch.lookingFor(now)
  if look >= StallAfter:
    result = Waiting(kind: wkWatching, path: title, silent: look, job: NoJob)

func findSession*(state: AppState; id: SessionId): int =
  ## The index of open file `id` in `sessions`; -1 when it is not open.
  for i, s in state.sessions:
    if s.id == id: return i
  -1

func findTrace*(state: AppState; trace: int): int {.raises: [].} =
  ## The index in `sessions` of the file that holds survey-wide trace id
  ## `trace`; -1 when no open file does.
  for i, s in state.sessions:
    if trace in s: return i
  -1

func surveyStatus*(j: Joined; d: TraceDetail): SurveyStatus =
  ## What the join `j` of a trace's file did for `d`: `ssUnmatched` when it
  ## changed some of its keys (the survey rows show them) or when no match
  ## covers it.
  if j.plan.traces == 0 or d.joined != {}: return ssUnmatched
  if not d.keys.isSeismic: return ssAux
  if j.plan.unmatched.binarySearch(d.trace) >= 0: ssNotIn else: ssAgrees

proc surveyStatuses*(st: AppState; traces: openArray[TraceDetail]): seq[SurveyStatus] =
  ## `surveyStatus` of each trace, by the join of its file.
  result = newSeq[SurveyStatus](traces.len)
  for k, d in traces:
    let i = st.findTrace(d.id)
    if i >= 0 and d.problem.len == 0:
      let j = st.joinedOf(st.sessions[i].id)
      if j >= 0: result[k] = surveyStatus(st.joins[j], d)

const FirstCalendarSecond = -62_135_596_800.0 ## 0001-01-01 00:00:00 UTC

proc utcWords*(t: float64): string {.raises: [].} =
  ## A POSIX time as "2026-03-01 12:00:00 UTC". A time before the year 1, beyond
  ## `MaxKeptTime` or not a number is said in seconds ("1e+300 s, not a calendar time").
  if t >= FirstCalendarSecond and t <= MaxKeptTime:
    fromUnix(int64(floor(t))).utc.format("yyyy-MM-dd HH:mm:ss") & " UTC"
  else: $t & " s, not a calendar time"

func ruleEditsOf*(state: AppState; i, t: int): set[TraceEdit] =
  ## The edits a project rule holds for trace `t` of `sessions[i]` (none for an auxiliary
  ## trace, a file that is not open, or no rules).
  if state.traceRules.len == 0 or i < 0: return
  let f = state.sessions[i].filePtr
  if f == nil or not f[].hasKeys or t notin 0 ..< f[].len or not isSeismic(f[].index, t): return
  let m = state.traceRules.markOf(f[].index.keys[t]) # (the index's keys, in memory)
  if rkReversed in m.kinds: result.incl teReversed
  if rkKilled in m.kinds: result.incl teKilled
  if rkExcluded in m.kinds: result.incl teExcluded

func traceFileEdits*(state: AppState; trace: int): set[TraceEdit] =
  ## The edits of survey-wide trace `trace` that its file's own list holds, rules left out:
  ## what a click on the trace's menu gives or takes away; none for a trace no open file has.
  let i = state.findTrace(trace)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    result = state.edits[state.keyOf(state.sessions[i].path)].editsOf(trace - state.sessions[i].base)

func traceEdits*(state: AppState; trace: int): set[TraceEdit] =
  ## The edits of survey-wide trace `trace` now, the file's own and the project's rules'
  ## (`ruleEditsOf`): what the picture shows; none for a trace no open file has.
  result = state.traceFileEdits(trace)
  let i = state.findTrace(trace)
  if i >= 0: result = result + state.ruleEditsOf(i, trace - state.sessions[i].base)

proc editsRevision*(state: AppState): int =
  ## Changes whenever what `editsAt` gives for any path may have changed: a file's edits shown
  ## (`FileEdits.revision`), or an entry moved to another path or dropped. The UI thread's.
  state.editsMoved + shownChangesHere()

func editsAt*(state: AppState; path: string): lent FileEdits =
  ## The edits of the file at `path`; none when it has none. Not a copy
  ## (`getOrDefault` copies the lists and the whole history).
  if state.keyOf(path) in state.edits:
    return state.edits[state.keyOf(path)]
  state.noEdits

type
  EditsSnapshot* = object
    ## A copy of the per-file edits, for a worker. `byKey` is `edits`;
    ## `alias` is `editKey` (a path opened under another name, to the key).
    byKey*: Table[string, FileEdits]
    alias*: Table[string, string]

proc editsSnapshot*(state: AppState): EditsSnapshot =
  ## Copies the edits and their path aliases. The UI thread takes this
  ## before a job is submitted; the worker must not read `AppState`.
  result.byKey = state.edits
  result.alias = state.editKey

func ownAt*(state: AppState; path: string; trace: int): tuple[has: bool; filter: OwnFilter] =
  ## The own filter of file-index `trace` at `path`; none when the file has none.
  if state.keyOf(path) in state.edits:
    result = state.edits[state.keyOf(path)].ownOf(trace)

proc shownOwnAt*(state: AppState; path: string; trace: int):
    tuple[has: bool; filter: OwnFilter] =
  ## The own filter of file-index `trace` at `path` as the plot runs it: `ownAt`'s, with a
  ## project rule's filter on a trace the file gives none and a rule's exclusion (which runs
  ## the trace's own filter instead of the plot's). The file's own when no rule edits the
  ## trace or the file is not open.
  result = state.ownAt(path, trace)
  if state.traceRules.len == 0 or trace < 0: return
  for s in state.sessions:
    if s.path == path and s.filePtr != nil:
      let eff = state.traceRules.effectiveEdits(s.filePtr[], state.editsAt(path),
        trace .. trace)
      if eff.ruled.len > 0:
        result = (false, OwnFilter())
        for f in eff.own:
          if f.trace == trace: result = (true, f.filter)
      return

func shiftLine*(state: AppState; p: Panel): string =
  ## What the plot says of the time shifts of the traces it shows, in the
  ## place it names an own filter: "Trace 12: shifted +8 ms", or how many.
  ## "" when none is shifted.
  if p.layers.len == 0 or not p.laidOut or p.shown.len == 0: return ""
  let i = state.findSession(p.layers[0].source.file)
  if i < 0: return ""
  let e = state.editsAt(state.sessions[i].path)
  var ms = newSeq[float64](p.shown.len)
  for k, t in p.shown:
    ms[k] = e.shiftOf(t)
  shiftNote(p.shown[0], ms)

func traceIsSeismic*(state: AppState; id: int): bool =
  ## Whether survey-wide trace `id` is seismic data. An auxiliary trace, or
  ## one whose file is not open, is not.
  let i = state.findTrace(id)
  if i < 0: return false
  let s = state.sessions[i]
  let local = id - s.base
  let f = s.filePtr
  f != nil and local in 0 ..< f[].len and isSeismic(f[].index, local)

func seismicIds*(state: AppState; ids: openArray[int]): seq[int] =
  ## The seismic traces of `ids` (survey-wide). An auxiliary trace is left out.
  for id in ids:
    if state.traceIsSeismic(id): result.add id

func shownShift*(state: AppState; id: int): float64 =
  ## The time shift of survey-wide trace `id`, in milliseconds; 0 for none.
  let i = state.findTrace(id)
  if i < 0: return 0.0
  let s = state.sessions[i]
  state.editsAt(s.path).shiftOf(id - s.base)

func firstAux*(state: AppState; file: int): int =
  ## The file index of the first auxiliary trace of `sessions[file]`, or -1.
  if file < 0 or file > state.sessions.high: return -1
  let s = state.sessions[file]
  let f = s.filePtr
  if f == nil: return -1
  for t in 0 ..< f[].len:
    if not isSeismic(f[].index, t): return t
  -1

proc ownChangesSamples*(state: AppState; w: SpectrumWindow): bool =
  ## Whether a trace `w` shows has an own filter that changes its samples
  ## (a frequency filter, or one that runs instead of the plot's).
  for t in w.traces:
    let i = state.findTrace(t)
    if i >= 0:
      let s = state.sessions[i]
      let (has, f) = state.shownOwnAt(s.path, t - s.base)
      if has and f.changesSamples: return true
  false

func hasEditAt*(state: AppState; path: string; trace: int; edit: TraceEdit): bool =
  ## Whether file-index `trace` at `path` has edit `edit`.
  state.keyOf(path) in state.edits and state.edits[state.keyOf(path)].has(edit, trace)

func editsOf*(state: AppState; panelIndex: int): lent FileEdits =
  ## The edits of the file `panels[panelIndex]` shows; none when it shows
  ## none or the file has none. Not a copy: the screen asks every frame, so
  ## pass it on rather than keep it in a `let`, which copies.
  # Not an `if` expression: Nim 2.4.2 copies its branch into a temporary
  # and returns a view of that, freed on return.
  let i = state.shownFile(panelIndex)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    return state.edits[state.keyOf(state.sessions[i].path)]
  state.noEdits

func shownTraces(state: AppState; panelIndex: int): (int, Slice[int]) =
  ## The index in `sessions` of the file `panels[panelIndex]` shows, and the
  ## traces of the gather it shows; -1 for none.
  result = (-1, 0 .. -1)
  let i = state.shownFile(panelIndex)
  if i >= 0:
    let g = state.panels[panelIndex].layers[0].source.gather
    if g in 0 ..< state.sessions[i].gathers.len:
      result = (i, state.sessions[i].gathers[g].traces)

func compareOnGather*(state: AppState; panelIndex: int): bool =
  ## Whether a trace of the gather the panel shows fed a filled slot.
  let (i, traces) = state.shownTraces(panelIndex)
  if i < 0: return false
  let path = state.sessions[i].path
  template hit(slot: CompareSlot): bool =
    slot.filled and slot.path == path and slot.trace >= 1 and (slot.trace - 1) in traces
  hit(state.compareA) or hit(state.compareB)

func effectiveKey(state: AppState; i: int; traces: Slice[int]): array[7, int] =
  ## What the kept effective edits are made from. `editsMoved` is in it: a path moved onto
  ## another path's edits (`link`) may stand at the same revision as the ones it had.
  let s = state.sessions[i]
  [int(s.id), traces.a, traces.b, s.keysRevision, state.rulesRevision,
    state.editsAt(s.path).revision, state.editsMoved]

proc keepEffectiveOf(state: var AppState; k, i: int; traces: Slice[int]) =
  ## Makes the effective edits (the file's own with the project's rules) of the gather
  ## `traces` of `sessions[i]` that `panels[k]` shows, in one pass, and keeps them for the
  ## panel, unless those kept are of the same session, gather, keys, rules and edits: then
  ## nothing is made or copied.
  let key = state.effectiveKey(i, traces)
  let id = int(state.panels[k].id)
  if id in state.effective and state.effective[id].valid and state.effective[id].key == key:
    return
  let s = state.sessions[i]
  state.effective[id] = EffectiveCache(valid: true, key: key,
    data: state.traceRules.effectiveEdits(s.filePtr[], state.editsAt(s.path), traces))

proc effectiveFor(state: var AppState; k, i: int; traces: Slice[int]): EffectiveEdits =
  ## A copy of the effective edits of that gather (`keepEffectiveOf`), for a read's request.
  state.keepEffectiveOf(k, i, traces)
  state.effective[int(state.panels[k].id)].data

func effectiveOnHand(state: AppState; k: int): bool =
  ## Whether what `effectiveFor` last made for `panels[k]` is still what that gather would
  ## give now.
  let (i, traces) = state.shownTraces(k)
  let id = int(state.panels[k].id)
  i >= 0 and id in state.effective and state.effective[id].valid and
    state.effective[id].key == state.effectiveKey(i, traces)

func cachedEffective*(state: AppState; k: int): lent EffectiveEdits =
  ## What `effectiveFor` last made for `panels[k]` when it is still what that gather would
  ## give now; else none. The screen asks this every frame and makes nothing.
  if state.effectiveOnHand(k):
    return state.effective[int(state.panels[k].id)].data
  state.noEffective

func keptEffectives*(state: AppState): int {.inline.} =
  ## How many panels' effective edits are kept (a test's hook).
  state.effective.len

proc keepEffective(state: var AppState) =
  ## Makes the effective edits of every panel's gather when rules are in force and they are
  ## not on hand yet, so the header strip and the marks' menu say a rule's edit on the first
  ## frame, not after the first read has been asked for. Without rules nothing is kept (a
  ## panel is never taken away, so there is at most one entry a panel).
  if state.traceRules.len == 0:
    if state.effective.len > 0: state.effective.clear()
    return
  for k in 0 ..< state.panels.len:
    let (i, traces) = state.shownTraces(k)
    if i >= 0 and state.sessions[i].filePtr != nil and traces.b >= traces.a:
      state.keepEffectiveOf(k, i, traces)

proc ownLine*(state: AppState; p: Panel): string =
  ## What the plot says of the own filters of the traces it shows, in the
  ## place it names its filters: "Trace 12: own filter, band-pass 10-60 Hz",
  ## or "N traces have their own filter". "" when none change the samples.
  if p.layers.len == 0 or not p.laidOut or p.shown.len == 0: return ""
  let i = state.findSession(p.layers[0].source.file)
  if i < 0: return ""
  let pk = state.findPanel(p.id)
  if pk < 0: return ""
  let e = addr state.editsAt(state.sessions[i].path) # (no copy of the edits)
  let eff = addr state.cachedEffective(pk) # (a rule's, cached; no copy)
  var own = newSeq[OwnFilter](p.shown.len)
  for k, t in p.shown:
    var (has, f) = e[].ownOf(t)
    if eff[].ruled.len > 0 and eff[].markAt(t).isSome: (has, f) = eff[].ownFilterAt(t)
    if has: own[k] = f
  ownShownWords(p.shown[0], own)

proc reverseLine*(state: AppState; p: Panel): string =
  ## What the plot says of the reversed traces it shows, in the place it
  ## names an own filter: "Trace 12: reversed", or how many. "" for none.
  if p.layers.len == 0 or not p.laidOut or p.shown.len == 0: return ""
  let i = state.findSession(p.layers[0].source.file)
  if i < 0: return ""
  let pk = state.findPanel(p.id)
  if pk < 0: return ""
  let e = addr state.editsAt(state.sessions[i].path) # (no copy of the edits)
  let eff = addr state.cachedEffective(pk) # (no copy)
  var on = newSeq[bool](p.shown.len)
  var ruled: seq[RuleMark] # (the rules' edits as the panel keeps them: no walk of the keys)
  for k, t in p.shown:
    if e[].has(teReversed, t): on[k] = true
    if eff[].ruled.len > 0:
      let m = eff[].markAt(t)
      if m.isSome and rkReversed in m.get.kinds: ruled.add m.get
  result = reverseShownWords(p.shown[0], on)
  if ruled.len > 0 and ruled.len <= 3: # (one for each trace named; more: how many)
    for m in ruled:
      result.add (if result.len > 0: "; " else: "") & "Trace " & $(m.trace + 1) &
        ": reversed " & (if rkReversed in m.everywhere: "in all records"
        else: "from " & utcWords(m.since[rkReversed]) & " on") & " by a project rule"
  elif ruled.len > 3:
    result.add (if result.len > 0: "; " else: "") & $ruled.len &
      " traces are reversed by a project rule"

func gatherEdited*(state: AppState; panelIndex: int): bool =
  ## Whether a trace of the gather `panels[panelIndex]` shows has an edit,
  ## shown or kept (an edit an agent hid for the session): then the display
  ## header has a row for them.
  let (i, traces) = state.shownTraces(panelIndex)
  i >= 0 and ((state.keyOf(state.sessions[i].path) in state.edits and
    (state.edits[state.keyOf(state.sessions[i].path)].anyIn(traces) or
    state.edits[state.keyOf(state.sessions[i].path)].anyKeptIn(traces))) or
    state.cachedEffective(panelIndex).ruled.len > 0) # (a project rule edits one)

proc missing(what: string) {.noinline, noreturn.} =
  raise newException(KeyError, what)

func panel*(state: AppState; id: PanelId): lent Panel =
  ## Panel `id`. Raises `KeyError` when there is none.
  let i = state.findPanel(id)
  if i < 0: missing($id & " does not exist")
  state.panels[i]

func session*(state: AppState; id: SessionId): lent Session =
  ## Open file `id`. Raises `KeyError` when it is not open.
  let i = state.findSession(id)
  if i < 0: missing($id & " is not open")
  state.sessions[i]

proc mailbox(state: AppState): Poster =
  ## A handle to the inbox, as workers have (tests import this module with
  ## `{.all.}` to post as a reader would).
  state.inbox.poster

proc report*(state: var AppState; severity: Severity; source, text: string) =
  ## Adds a message to the log: for what the frontend itself has to say (a
  ## dialog that could not be shown, a slow frame).
  state.log.add(severity, source, text)

# ---------------------------------------------------------------- helpers --

func plural(n: int; word: string): string =
  $n & " " & word & (if n == 1: "" else: "s")

proc enqueueMoves(state: var AppState; id: SessionId)
proc dropMoveBases(state: var AppState; id: SessionId)

func surveyMatchable(state: AppState): bool =
  ## Whether a file can still be matched to the project's survey. Station
  ## moves do not wait for a survey that failed to be restored.
  state.project.dir.len > 0 and state.project.doc.hasSurvey and
    state.project.survey != srFailed

proc canonical*(path: string): string =
  ## `path` made absolute and normalized ("./a.sgy", "data/../a.sgy" and the
  ## full path name one file), without touching the disk: jobs compare files
  ## by these strings. As given, normalized, when there is no current
  ## directory to resolve it against.
  try:
    absolutePath(path).normalizedPath
  except OSError, ValueError:
    path.normalizedPath

proc treatOf*(state: AppState; path: string): TreatAs =
  ## What the user forced for the file at `path` (kind and order); nothing is forced for a
  ## file that has no choice.
  state.shownTreat(canonical(path))

proc treatPendingOf*(state: AppState; path: string): set[TreatPart] =
  ## The parts of what `treatOf` says that no job uses yet: a listing found them in a document
  ## that may be another content's, and the file's hash has not confirmed it.
  state.pendingParts(canonical(path))

proc ignore(state: var AppState; cmd: Command; why: string) =
  state.log.add(sevWarning, "commands", "Ignored \"" & $cmd.kind & "\": " & why & ".")

func needsKeepWords(level: AgentLevel): string =
  ## What an agent below keep is told. `admit` cannot be called here: that
  ## module imports this one.
  "It needs keep; this run is at " & agentLevelWord(level) &
    ". The user raises it in Settings > Agent"

proc refuseBelowKeep(state: var AppState; cmd: Command): bool =
  ## True when an agent below keep is ignored. A window, and an agent at keep
  ## or write, proceeds. The command is not applied.
  if cmd.origin == coWindow or state.agentLevel >= alKeep: return false
  state.ignore(cmd, needsKeepWords(state.agentLevel))
  true

proc refuseLook(state: var AppState; cmd: Command): bool =
  ## True when an agent at look is ignored. A window, and an agent at change
  ## or above, proceeds.
  if cmd.origin == coWindow or state.agentLevel >= alChange: return false
  state.ignore(cmd, needsKeepWords(state.agentLevel))
  true

proc logProblems(state: var AppState; source: string; problems: openArray[string]) =
  ## Logs `problems` as warnings, the first `MaxProblemLines` one by one and
  ## a count of the rest (`addProblems`).
  var notes: seq[Note]
  notes.addProblems(problems)
  for (severity, text) in notes: state.log.add(severity, source, text)

func samePath*(a, b: string): bool =
  ## Whether two canonical paths (`canonical`) name one file: on Windows,
  ## where a drive's names are not case-sensitive, those that differ in case
  ## only do; elsewhere none do.
  when defined(windows): cmpIgnoreCase(a, b) == 0
  else: a == b

proc seismicAt(state: AppState; path: string): bool =
  ## Whether `path` names a seismic file the program has open, is opening or
  ## closing, or lists: what it writes of its own never goes over one
  ## (Working rules: a loaded file is never changed). On Windows `C:\Data\A.SGY`
  ## and `c:\data\a.sgy` are one file (`samePath`).
  let p = canonical(path)
  result = state.sessions.anyIt(samePath(it.path, p)) or
    state.opening.anyIt(samePath(it.path, p)) or
    state.closing.anyIt(samePath(it.path, p)) or state.files.find(p) >= 0 or
    state.survey.findFile(p) >= 0
  when defined(windows):
    result = result or state.files.entries.anyIt(samePath(it.path, p)) or
      state.survey.layers.anyIt(it.origin == loSurveyFile and samePath(it.path, p))

proc refusedWrite(state: var AppState; cmd: Command; path: string): bool =
  ## Says why `cmd` (an export) writes nothing to `path`, when it may not:
  ## no file named, or a seismic file named.
  result = true
  if path.len == 0: state.ignore(cmd, "no file was named")
  elif state.seismicAt(path):
    state.ignore(cmd, path & " is a seismic file viewSEG has open or lists, and " &
      "viewSEG never writes over one; choose another name")
  else: result = false

proc refusedExport(state: var AppState; cmd: Command): bool =
  ## `refusedWrite` of the document `cmd` names.
  state.refusedWrite(cmd, cmd.docPath)

func keeps*(origin: CommandOrigin): bool {.inline.} =
  ## Whether a change a command from `origin` makes reaches what is saved
  ## for the next run (the settings, the recent files and folders, the
  ## window arrangement): the user's in a window does; an agent's is for
  ## the session only (the user's decision). The one place that decides.
  origin == coWindow

proc takeSettings(state: var AppState; s: sink Settings) =
  ## Makes `s` the settings in effect, noting a change when it is one (as
  ## saved: a value that is not a number equals itself).
  if settingsDocument(s) != settingsDocument(state.settings):
    state.settings = s
    state.jobs.setItemThreads(state.settings.itemThreads)
    inc state.settingsRev

proc keepSettings(state: var AppState; s: sink Settings) =
  ## Makes `s` the settings kept for the next run, saved `SaveDelay` later.
  if settingsDocument(s) != settingsDocument(state.kept):
    state.kept = s
    inc state.keptRev
    state.changedAt = getMonoTime()

func stores*(origin: CommandOrigin; need: KeepNeed; level: AgentLevel): bool {.inline.} =
  ## Whether a command from `origin` writes what a save keeps, at `level`.
  ## A window always does. An agent does only when `admitsKept` says so, so a
  ## change never is, and a keep is only from keep up. The level does not
  ## constrain the window. The one test a module outside this file calls.
  origin == coWindow or admitsKept(level, need)

template commitKept(state: var AppState; origin: CommandOrigin; need: KeepNeed;
    effect, saved: untyped) =
  ## Edits what is in effect (`effect`). Edits what a save writes (`saved`)
  ## only when `stores`. A keep or a write an agent may not store is marked,
  ## so the command's result can say it was not kept. A picture kept later
  ## uses the same two blocks.
  effect
  if stores(origin, need, state.agentLevel):
    saved
  elif origin != coWindow and need != knChange:
    state.notKept = true

const
  KeptUndoCap = 32
  AgentEntryWords = "not kept, because the entry is the agent's for this session"
    ## said when an edit cannot apply to what a save writes

proc applyEdit*[T](state: var AppState; origin: CommandOrigin; need: KeepNeed;
    live: var T; kept: var T; split: bool;
    edit: proc(value: var T): KeptFit): EditKept =
  ## Applies `edit` to `live`, and again to `kept` when `stores` and `split`.
  ## `kept` is never assigned from `live`. When `split` is false the two are
  ## the same storage and `edit` runs once. A later site passes its own `edit`.
  let storing = stores(origin, need, state.agentLevel)
  if not split:
    let fit = edit(live)
    if not storing and origin != coWindow and need != knChange:
      state.notKept = true
    return EditKept(fit: fit, stored: storing and fit == kfApplied, agentEntry: false)
  let onLive = edit(live)
  if not storing:
    if origin != coWindow and need != knChange:
      state.notKept = true
    return EditKept(fit: onLive, stored: false, agentEntry: false)
  let onKept = edit(kept)
  if onKept == kfAbsent:
    if origin != coWindow and need != knChange:
      state.notKept = true
    EditKept(fit: kfAbsent, stored: false, agentEntry: true)
  elif onKept == kfApplied:
    EditKept(fit: kfApplied, stored: true, agentEntry: false)
  else:
    EditKept(fit: onLive, stored: false, agentEntry: false)

proc editOverlay*[T](state: var AppState; origin: CommandOrigin; need: KeepNeed;
    overlay: var Overlay[T]; document: var T;
    edit: proc(value: var T): KeptFit): EditKept =
  ## The edit on an overlay beside `document`. Below keep, only the overlay
  ## changes. When the origin keeps, `edit` runs on the document too, and an
  ## entry that is not there is left unwritten.
  let storing = stores(origin, need, state.agentLevel)
  if not storing and not overlay.on:
    overlay = Overlay[T](on: true, value: document)
  if overlay.on:
    result = state.applyEdit(origin, need, overlay.value, document, true, edit)
    if storing and not result.agentEntry and overlay.value == document:
      overlay.on = false
  else:
    result = state.applyEdit(origin, need, document, document, false, edit)

proc pushKept(state: var AppState; step: KeptStep) =
  ## Remembers a window edit so undo can put both copies back.
  state.keptRedo.setLen 0
  state.keptUndo.add step
  if state.keptUndo.len > KeptUndoCap: state.keptUndo.delete 0

template change(state: var AppState; by: CommandOrigin; s, edit: untyped) =
  ## Changes the settings by `edit`, made on `s`: those in effect, and,
  ## when `keeps(by)`, those kept for the next run the same way. Every
  ## change of the settings goes through here. `edit` runs on each copy in
  ## turn, with the state as it was before, so it says what changes (a file
  ## put first among the recent ones, the fields a window changed: `carried`
  ## from `state.settings`), not what the settings become.
  if keeps(by):
    var s = state.kept
    edit
    state.keepSettings(s)
  block:
    var s = state.settings
    edit
    state.takeSettings(s)

func wantsTemplate(state: AppState): bool =
  ## Whether a plot leaves out the traces the record's template does not list.
  state.panels.anyIt(it.layers.len > 0 and it.layers[0].filter.templateOnly)

func templateTraces(state: AppState; k: int): (bool, seq[int], int) =
  ## What the template of the record `panels[k]` shows says of its traces, when its check
  ## (`recordQc`) is of that record as it is now and found the traces' stations: whether it
  ## is known, the file's traces the template does not list (ascending), and how many seismic
  ## traces the record holds.
  let (i, traces) = state.shownTraces(k)
  if i < 0: return
  let s = state.sessions[i]
  let q = state.recordQc
  if q.job == NoJob and q.key.file == s.id and q.key.keys == s.keysRevision and
      q.key.gather == state.panels[k].layers[0].source.gather and q.onStations and
      q.hits[mfUnlisted].state == fsDone:
    result[0] = true
    for t in q.hits[mfUnlisted].traces: result[1].add t - s.base
    result[1].sort()
    result[2] = traces.len - (if q.hits[mfAuxiliary].state == fsDone: q.hits[mfAuxiliary].traces.len
      else: 0)

func killedInTraces(state: AppState; i: int; traces: Slice[int]): seq[int] =
  ## The traces of `traces` (file indices of `sessions[i]`) killed by the file's own edit or
  ## by a project rule (`tracerules`), ascending: what everything that leaves killed traces
  ## out asks.
  let s = state.sessions[i]
  if s.filePtr == nil: state.editsAt(s.path).listIn(teKilled, traces)
  else: state.traceRules.killedIn(s.filePtr[], state.editsAt(s.path), traces)

func shownKilled(state: AppState; k, i: int; traces: Slice[int]): seq[int] =
  ## `killedInTraces` of `traces` of `sessions[i]`, taken from the effective edits `panels[k]`
  ## keeps when it shows that gather and they are on hand (no walk of the keys every frame);
  ## else, or with no panel (`k` -1), made.
  if k >= 0 and state.traceRules.len > 0 and state.shownTraces(k) == (i, traces) and
      state.effectiveOnHand(k):
    return state.cachedEffective(k).killed
  state.killedInTraces(i, traces)

func traceKilled(state: AppState; i, t: int): bool =
  ## Whether trace `t` of `sessions[i]` is killed by the file's own edit or by a rule.
  let s = state.sessions[i]
  state.editsAt(s.path).has(teKilled, t) or
    (s.filePtr != nil and state.traceRules.ruleHolds(s.filePtr[], t, rkKilled))

func reversedOwnOrRule*(state: AppState; s: Session; t: int): bool =
  ## Whether trace `t` of `s` is reversed by the file's own edit or by a project rule (not
  ## counting reverse-all): the pilot's own reversal a correlation applies.
  state.editsAt(s.path).has(teReversed, t) or
    (s.filePtr != nil and state.traceRules.ruleHolds(s.filePtr[], t, rkReversed))

func traceReversed(state: AppState; s: Session; t: int): bool =
  ## Whether trace `t` of `s` is reversed as the plot shows it: `reversedOwnOrRule`
  ## against reverse-all (`effectivelyReversed`'s rule).
  state.reversedOwnOrRule(s, t) != state.editsAt(s.path).allReversed

func hiddenOf(state: AppState; k: int; path: string; traces: Slice[int]): seq[int] =
  ## The traces of `traces` (the gather `panels[k]` shows, of the file at `path`) its reader
  ## leaves out, ascending: the killed ones when they are hidden (a setting), and, with the
  ## filter's `templateOnly` and a template known for the record, those the template does
  ## not list.
  if state.settings.hideKilled:
    let i = state.shownTraces(k)[0]
    result = if i >= 0: state.shownKilled(k, i, traces)
             else: state.editsAt(path).listIn(teKilled, traces)
  if state.panels[k].layers.len > 0 and state.panels[k].layers[0].filter.templateOnly:
    let (known, unlisted, _) = state.templateTraces(k)
    if known:
      if result.len == 0: result = unlisted
      else:
        result.add unlisted
        result.sort()
        result = result.deduplicate(isSorted = true)

func templateAvailable(state: AppState; k: int): bool

func templatePending(state: AppState; k: int): bool =
  ## Whether `panels[k]` asks for the template's traces only, for the record the check
  ## (`recordQc`) is to look at, and the check has not answered yet: the plot is read once it
  ## has, with the traces the template lists. An answer that finds no template, a failed or a
  ## stopped check end the wait. Nothing is asked while the option is off.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return false
  template layer: untyped = state.panels[k].layers[0]
  if not layer.filter.templateOnly or layer.source.kind != lsRecord: return false
  let g = state.selection.activeGather
  if g.file != layer.source.file or g.gather != layer.source.gather: return false
  let i = state.findSession(g.file)
  if i < 0 or g.gather notin 0 ..< state.sessions[i].gathers.len: return false
  if state.templateTraces(k)[0] or not state.templateAvailable(k): return false
  let q = state.recordQc
  # (the answer of this record as it is now, found or not)
  let answered = q.job == NoJob and q.key.file == state.sessions[i].id and
    q.key.keys == state.sessions[i].keysRevision and q.key.gather == g.gather and
    q.hits[mfUnlisted].state != fsComputing
  not answered

proc reader(state: var AppState; k: int): lent PanelReader =
  ## The reader of `panels[k]`, started when first needed.
  if state.readers[k].isNil:
    state.readers[k] = newPanelReader(state.panels[k].id, state.inbox.poster,
      state.jobs.holdRelease)
  state.readers[k]

proc newSource(state: var AppState; k: int) =
  ## Forgets what `panels[k]` knew about its traces: its layer 0 now shows
  ## something else, or nothing. Tells its reader.
  template p: untyped = state.panels[k]
  # The next gather or file is shown at the same scales (`carried`); a panel
  # that showed nothing yet, or shows nothing now, fits the new one.
  if p.layers.len == 0:
    p.carry = Viewport()
  elif p.laidOut and p.layout.traces > 0 and p.view.traces.width > 0:
    p.carry = p.view
    p.carryLayout = p.layout
  inc p.requestGen
  p.sourceGen = p.requestGen
  p.layout = PanelLayout()
  p.shown.setLen 0
  p.known = {}
  p.kind = gkUnknown
  p.pending = ReadRequest()
  p.level = Level()
  p.viewLevel = Level()
  p.relevel = true # the new record's
  p.levelSince = p.requestGen
  p.levelAsked = false
  p.basis = ReadRequest()
  p.back.setLen 0
  inc p.revision
  state.tiles[k].setLen 0
  state.unread.keepItIf(it.panel != p.id)
  # A reader stuck in a drive that does not answer would never take the new
  # source: it is left to end on its own, and a new one takes it.
  if not state.readers[k].isNil and state.readers[k].silentFor >= StallAfter:
    state.readers[k].abandon()
  var src = ReaderSource(gen: p.sourceGen)
  var busy = false
  p.templateWait = false
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = state.findSession(p.layers[0].source.file)
    let g = p.layers[0].source.gather
    if i >= 0 and g in 0 ..< state.sessions[i].gathers.len:
      let s = state.sessions[i]
      p.kind = s.gathers[g].kind
      p.hidden = state.hiddenOf(k, s.path, s.gathers[g].traces)
      if state.templatePending(k):
        # which traces the template lists is not known: read once it is, not twice
        p.templateWait = true
        busy = true
      elif state.jobs.hold(s.path):
        src = ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id, path: s.path,
          size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order, hidden: p.hidden, traceNames: s.traceNames)
        state.heldBack.keepItIf(it != p.id)
      elif s.path == state.joining.path and state.joining.step == jpJoining:
        busy = true # shown once the join is done
        if p.id notin state.joining.paused: state.joining.paused.add p.id
      else:
        busy = true
        if p.id notin state.heldBack: state.heldBack.add p.id
        state.log.add(sevWarning, s.name, s.name & " is busy (a job needs it to itself), " &
          "so it is not shown.")
  # Nothing to read (no file, or a file with no traces): the reader posts no
  # layout, so the empty one stands, and the panel says so instead of waiting.
  p.laidOut = src.file.isNil and not busy
  if not src.file.isNil or not state.readers[k].isNil:
    state.reader(k).show(src)

proc followHidden(state: var AppState) =
  ## After every change: a panel whose gather's killed traces, hidden (a
  ## setting), are not those its reader leaves out (a kill, a restore, an
  ## undo, the setting turned on or off) shows its gather again without
  ## them (or with them), at the same scales and place.
  for k in 0 ..< state.panels.len:
    if state.panels[k].templateWait:
      if not state.templatePending(k): state.newSource(k) # the check answered: read it now
      continue
    let (i, traces) = state.shownTraces(k)
    if i >= 0:
      if state.templatePending(k): continue # the check is made again: the plot stays as it is
      let want = state.hiddenOf(k, state.sessions[i].path, traces)
      if want != state.panels[k].hidden: state.newSource(k)

func fileHasAuxiliary(state: AppState; file: SessionId): bool =
  ## Whether `file` holds an auxiliary trace, from the record list's counts.
  let i = state.findSession(file)
  if i >= 0:
    for r in state.sessions[i].records:
      if r.aux > 0: return true
  false

func auxEmptyText*(state: AppState; k: int): string =
  ## What the Aux window says in place of the plot when that record's auxiliary
  ## traces are not drawn. "" when this is not the Aux window, the layout is not
  ## known, or traces are drawn.
  ## The Aux window keeps only auxiliary traces, and the only other traces it
  ## leaves out are the killed ones when they are hidden. An empty layout of a
  ## record that has auxiliary traces, with killed traces hidden, is every
  ## auxiliary trace killed and hidden. A record with none says it has none.
  result = ""
  if k < 0 or k >= state.panels.len: return
  template p: untyped = state.panels[k]
  if p.role != prAux or not p.laidOut or p.layers.len == 0 or p.layout.traces > 0:
    return
  result = "This record has no auxiliary traces."
  if p.layers[0].source.kind != lsRecord: return
  let i = state.findSession(p.layers[0].source.file)
  let g = p.layers[0].source.gather
  if i >= 0 and g in 0 ..< state.sessions[i].records.len and
      state.sessions[i].records[g].aux > 0 and state.settings.hideKilled:
    result = "Every auxiliary trace of this record is killed and hidden."

proc applyRememberedTraces(state: AppState; file: SessionId; filter: var TraceFilter) =
  ## The Seismic / Aux choice a plot of `file` shows. A file with auxiliary
  ## traces takes the choice a new plot starts with. A file with none shows
  ## its seismic traces; the remembered choice is not written here.
  if state.fileHasAuxiliary(file):
    filter.seismic = state.settings.plot.seismic
    filter.auxiliary = state.settings.plot.auxiliary
  else:
    filter.seismic = true
    filter.auxiliary = false
  filter.templateOnly = state.settings.plot.templateOnly

const SignatureOverlap = 0.45

const SignatureHeader = HeaderChoice(auto: false, fields: @[hfTraceId, hfTrace])
  ## a signature file's display header: the trace's name from its layout, then its number

proc followAux(state: var AppState) =
  ## The Aux window's panel shows the auxiliary traces of the record the Seismic window
  ## shows, and nothing while the window is closed or the Seismic window shows no file. Called
  ## when the Seismic window's source changes and after every command: it starts no read
  ## while it already shows that record, and none while closed. It sets neither the
  ## selection's active record nor anything a record-level job keys on.
  let a = state.auxIndex
  if a < 0: return
  let m = state.findPanel(MainPanel)
  let on = state.auxOpen and m >= 0 and state.shownFile(m) >= 0
  if not on:
    if state.panels[a].layers.len > 0:
      state.panels[a].layers.setLen 0
      state.newSource(a)
    return
  let src = state.panels[m].layers[0].source
  let i = state.findSession(src.file)
  let reversed = state.editsAt(state.sessions[i].path).allReversed
  if state.panels[a].layers.len == 0:
    var layer = recordLayer(src.file, src.gather)
    layer.display = state.settings.aux.display
    layer.filter = auxFilter()
    layer.reversed = reversed
    state.panels[a].layers.add layer
    state.panels[a].header = state.settings.aux.header
    state.newSource(a)
  else:
    template layer: untyped = state.panels[a].layers[0]
    if layer.source.kind != lsRecord or layer.source.file != src.file or
        layer.source.gather != src.gather:
      if layer.source.kind != lsRecord or layer.source.file != src.file:
        layer.filter.components = {}
        state.panels[a].componentCodes.setLen 0
        state.panels[a].componentCounts.setLen 0
        state.panels[a].componentSensors.setLen 0
      layer.source = LayerSource(kind: lsRecord, file: src.file, gather: src.gather)
      layer.reversed = reversed
      state.newSource(a)

proc show(state: var AppState; panel: PanelId; file: SessionId; gather: int) =
  ## Points layer 0 of `panel` at `gather` of `file`. A later record of the
  ## same file keeps the filter, including which components are off. Another
  ## file, or a new plot, takes the Seismic / Aux choice a new plot starts
  ## with (a file with no auxiliary traces shows its seismic traces, and that
  ## does not change the choice) and starts its component buttons all on. A
  ## new plot also takes the display, order and filters chosen last.
  let k = state.findPanel(panel)
  if k < 0: return
  if state.panels[k].layers.len == 0: # a new plot: as the user last had one
    var layer = recordLayer(file, gather)
    layer.display = state.settings.plot.display
    layer.processing = state.settings.plot.processing
    layer.order = state.settings.plot.order
    state.applyRememberedTraces(file, layer.filter)
    state.panels[k].layers.add layer
    state.panels[k].header = state.settings.plot.header
  else:
    # Another file: the component buttons start all on, and the Seismic / Aux
    # choice is the one remembered. A later record of this file keeps both.
    var otherFile = true
    if state.panels[k].layers[0].source.kind == lsRecord:
      otherFile = state.panels[k].layers[0].source.file != file
    if otherFile:
      state.panels[k].layers[0].filter.components = {}
      state.panels[k].componentCodes.setLen 0
      state.panels[k].componentCounts.setLen 0
      state.panels[k].componentSensors.setLen 0
      state.applyRememberedTraces(file, state.panels[k].layers[0].filter)
    state.panels[k].layers[0].source = LayerSource(kind: lsRecord, file: file, gather: gather)
  # Reversing every trace is an edit of the file: each file shows its own.
  let i = state.findSession(file)
  state.panels[k].layers[0].reversed = i >= 0 and
    state.editsAt(state.sessions[i].path).allReversed
  # A record whose traces are all auxiliary opens with Aux on, not as an empty panel.
  if i >= 0 and gather in 0 ..< state.sessions[i].records.len:
    let r = state.sessions[i].records[gather]
    if r.seismic == 0 and r.aux > 0 and not state.panels[k].layers[0].filter.auxiliary:
      state.panels[k].layers[0].filter.auxiliary = true
      let s = state.sessions[i]
      if state.auxOnNoted.len == 0: # once a session: the next file says the same
        state.auxOnNoted.add s.diskPath
        state.log.add(sevInfo, s.name, "Every trace of " & s.name & "'s record is " &
          (if s.isSignature: "a vibrator channel, including " & RecordedRefWords
            else: "an auxiliary trace") &
          ", so Aux is switched on: there are no seismic traces to show.")
  # A signature file's traces differ in scale by orders of magnitude (counts, forces, a
  # per-cycle value near 1e9): each is scaled on its own at first, and the display header names
  # the trace. A choice already made (any other gain; another header) wins; nothing but the
  # display changes, no sample.
  if i >= 0 and (state.panels[k].layers.len > 0):
    template layer: untyped = state.panels[k].layers[0]
    if state.sessions[i].isSignature:
      if layer.display.gain == dgAuto:
        layer.display.gain = dgNormalized
        state.panels[k].look = {lfGain}
        if layer.display.fills == {wfPositive}:
          layer.display.fills = {}
          state.panels[k].look.incl lfFills
        if layer.display.overlap == 1.0: # (bands that do not touch)
          layer.display.overlap = SignatureOverlap
          state.panels[k].look.incl lfOverlap
      if state.panels[k].header.auto: state.panels[k].header = SignatureHeader
    else:
      # (left a signature file: what its first look set goes back to the user's)
      if state.panels[k].header == SignatureHeader:
        state.panels[k].header = state.settings.plot.header
      let d = state.settings.plot.display
      if lfGain in state.panels[k].look and layer.display.gain == dgNormalized:
        layer.display.gain = d.gain
      if lfOverlap in state.panels[k].look and layer.display.overlap == SignatureOverlap:
        layer.display.overlap = d.overlap
      if lfFills in state.panels[k].look and layer.display.fills == {}:
        layer.display.fills = d.fills
      state.panels[k].look = {}
  state.selection.activeGather = GatherRef(file: file, gather: gather) # (before the read: it
  inc state.selection.revision # asks whether the record's template is known)
  state.newSource(k)
  if panel == MainPanel: state.followAux()

func gatherKind(state: AppState; layer: Layer): GatherKind =
  ## The kind of the gather `layer` shows; unknown for none.
  result = gkUnknown
  if layer.source.kind == lsRecord:
    let i = state.findSession(layer.source.file)
    if i >= 0 and layer.source.gather in 0 ..< state.sessions[i].gathers.len:
      result = state.sessions[i].gathers[layer.source.gather].kind

func slowDrive*(state: AppState; panel: PanelId): bool =
  ## Whether `panel`'s reads wait long for the drive (`SlowPer64`): it then
  ## reads further ahead, in larger reads.
  for s in state.speeds:
    if s.panel == panel: return s.ms >= SlowPer64
  false

proc timeRead(state: var AppState; t: Tile) =
  ## Takes in how long tile `t`'s read waited for the drive.
  if t.cached or t.chunks == 0 or t.request.count == 0: return
  let ms = t.readTime.inMicroseconds.float64 / 1000 * 64 / float64(t.request.count)
  for s in state.speeds.mitems:
    if s.panel == t.panel:
      s.ms = (s.ms + ms) / 2
      return
  state.speeds.add (t.panel, ms)

proc refreshAround(state: var AppState; k: int): bool

proc aroundSpecOf(state: var AppState; k: int): AroundSpec =
  ## What the reader and the inspector scale the traces of panel `panels[k]` on: the windows
  ## around their expected first breaks, when its display asks for them and the model gives
  ## some; empty otherwise.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or not p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0])):
    return
  discard state.refreshAround(k)
  let d = p.layers[0].display
  for c in state.arounds:
    if c.panel == p.id and c.info.mode == amOn:
      result = AroundSpec(entries: c.entries, t0Ms: p.layout.t0Ms, beforeMs: d.normBeforeMs,
        afterMs: d.normAfterMs, stat: d.normStat, percentile: d.clipPercentile)

proc aroundSigOf(state: var AppState; k: int): int =
  ## What the windows of panel `panels[k]` are of (0 when it has none): changes with the model.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or not p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0])):
    return 0
  discard state.refreshAround(k)
  for c in state.arounds:
    if c.panel == p.id and c.info.mode == amOn: result = c.sig

proc requestView(state: var AppState; k: int; readAhead = true) =
  ## Asks `panels[k]`'s reader for its view, unless the request sent last
  ## already covers it. On a slow drive (`slowDrive`) it reads further
  ## ahead, in larger reads. Without `readAhead`, and while the filters
  ## change one after another (`filterRun`), the view alone: each change
  ## filters what is on screen, a quarter of the work, and the read-ahead
  ## comes back with the next view.
  template p: untyped = state.panels[k]
  if p.layers.len == 0 or p.layout.traces == 0 or state.readers[k].isNil: return
  let slow = state.slowDrive(p.id)
  let sliding = not readAhead or (p.filterRun > 0 and p.requestGen == p.filterGen)
  let (ahead, kept, most) = if sliding: (0.0, 0.0, MaxAheadValues)
                            elif slow: (SlowReadAhead, SlowKeepAhead, SlowMaxAheadValues)
                            else: (ReadAhead, KeepAhead, MaxAheadValues)
  let flow = p.layers[0].displayPipeline(state.gatherKind(p.layers[0]))
  let filters = p.layers[0].processing.filterPipeline(p.layout)
  var reversed, killed, excluded: seq[int]
  var own: seq[FilterEntry]
  var shifts: seq[ShiftEntry]
  let (i, traces) = state.shownTraces(k)
  if i >= 0 and state.keyOf(state.sessions[i].path) in state.edits:
    template e: untyped = state.edits[state.keyOf(state.sessions[i].path)]
    reversed = e.listIn(teReversed, traces)
    killed = e.listIn(teKilled, traces)
    excluded = e.listIn(teExcluded, traces)
    own = e.plotFiltersIn(traces)
    shifts = e.shiftsIn(traces)
  let ownHz = (i >= 0 and state.keyOf(state.sessions[i].path) in state.edits and
    state.edits[state.keyOf(state.sessions[i].path)].ownNeedsWhole(traces)) or
    state.traceRules.anyFilter # (whole traces whatever a rule reaches)
  let shiftExtra = if i < 0 or state.keyOf(state.sessions[i].path) notin state.edits: 0
                   else: state.edits[state.keyOf(state.sessions[i].path)].shiftMargin(
                     traces, p.layout.dtMs)
  # While it filters, whole traces: a filter's margin grows as its ramp
  # narrows, and the samples the reader holds must still be enough after
  # a slider has moved, so that it filters them again without a read. The
  # filters' own margin is not worked out here: whole traces hold it, and
  # working it out takes processSEG long for narrow notches (seconds for a
  # few with many harmonics), on this thread, at every view. A trace's own
  # frequency filter asks for the same, so its edges are outside the window.
  # A time shift of k samples needs k more on each side (the move is one
  # way, and the margin is on both), added to the margin already asked for:
  # the shift runs before the display flow, which still needs its own margin
  # of the shifted samples, so the two add. An own filter does not combine
  # a margin here; it asks for the whole trace, as the plot's filters do.
  # Normalized for each trace takes its level from the whole trace, so a
  # zoom does not change it: whole traces here too.
  let wholeTraces = filters.len > 0 or ownHz or
    p.layers[0].normalizesWhole(state.gatherKind(p.layers[0]))
  let base = if wholeTraces:
               max(displayMargin(flow, p.layout.dtMs), p.layout.samples)
             else: displayMargin(flow, p.layout.dtMs)
  let margin = if shiftExtra <= 0: base
               elif base > high(int) - shiftExtra: high(int)
               else: base + shiftExtra
  let wiggles = p.layers[0].display.drawsWiggles
  if p.pending.gen == p.requestGen:
    # Enough on hand on every side: nothing to ask. The view itself on hand,
    # or on its way: the read-ahead is filled again once the request sent is
    # answered, so a key held down does not start a read every few frames
    # and finish none.
    if p.pending.covers(p.layout, p.view, margin, wiggles, keep = kept, readAhead = ahead,
        maxValues = most): return
    if p.pending.covers(p.layout, p.view, margin, wiggles) and
        not state.tiles[k].anyIt(it.request.gen == p.pending.gen):
      return
  var req = requestFor(p.layout, p.view, margin, readAhead = ahead, wiggles = wiggles,
    maxValues = most)
  if req.isEmpty: return
  inc p.requestGen
  req.gen = p.requestGen
  p.pending = req
  # The record's level is taken over all of the record (`basis`), whatever
  # the view later: its first request when that is all of it (a tile of it
  # gives the level), else every trace or every few, a few reads
  # (`recordRequest`): the reader works it out once the view is drawn, and
  # its first tile stands in meanwhile. The reader keeps those samples.
  let first = p.basis.isEmpty
  if first: p.basis = if req.wholeRecord(p.layout): req else: p.recordRequest(margin)
  if i >= 0 and state.traceRules.len > 0 and state.sessions[i].filePtr != nil:
    # the file's own edits with the project's rules (`tracerules`), made once for the gather
    let ruled = state.effectiveFor(k, i, traces)
    (reversed, killed, excluded, own) = (ruled.reversed, ruled.killed, ruled.excluded, ruled.own)
  let around = state.aroundSpecOf(k)
  let asked = ReaderRequest(read: req, fields: p.shownFields, flow: flow, around: around,
    filters: filters, filterAux: p.layers[0].processing.aux,
    flowAux: p.layers[0].flowReachesAux(state.gatherKind(p.layers[0])),
    clipPercentile: p.layers[0].display.clipPercentile, reversed: reversed, killed: killed,
    excluded: excluded, own: own, shifts: shifts,
    raw: state.settings.carriesRaw, scales: state.settings.amplitudeIn != aiCounts,
    chunkTraces: if slow: SlowChunkTraces else: 0,
    basis: first and req.sameReach(p.basis))
  if p.relevel and not p.levelAsked and not req.sameReach(p.basis):
    var whole = asked
    whole.read = p.basis
    (whole.read.gen, whole.read.margin, whole.read.envelope) = (req.gen, req.margin, false)
    whole.fields.setLen 0
    (whole.raw, whole.scales, whole.basis) = (false, false, false)
    whole.around = AroundSpec() # the level is not a window's
    state.readers[k].askLevel(whole)
    p.levelAsked = true
  state.readers[k].request asked

proc remember(state: var AppState; k: int) =
  ## Keeps `panels[k]`'s view for back, unless it is the one kept last or
  ## the panel shows nothing yet.
  template p: untyped = state.panels[k]
  if p.laidOut and p.view.traces.width > 0 and
      (p.back.len == 0 or not p.back[^1].sameSpans(p.view)):
    p.back.add p.view
    if p.back.len > MaxBack: p.back.delete(0)

proc refetch(state: var AppState; k: int; keepTiles: bool) =
  ## Drops the request sent last and asks again for `panels[k]`'s view:
  ## what a tile holds has changed.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.pending = ReadRequest()
  if not keepTiles:
    state.tiles[k].setLen 0
    p.level = Level()
    p.viewLevel = Level()
    (p.relevel, p.levelSince, p.levelAsked) = (true, p.requestGen, false)
  inc p.revision
  state.requestView(k)

proc resample(state: var AppState; k: int; relevel = false; readAhead = true) =
  ## Asks again for `panels[k]`'s view: what its samples hold has changed
  ## (the polarity, an edit, the filters). The tiles from before are drawn
  ## until the first one after the change comes (`drainInbox`), so the plot
  ## never goes blank; with `relevel`, that tile sets the panel's level
  ## again; without `readAhead`, the view alone is asked for.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.samplesGen = p.requestGen
  if relevel: (p.relevel, p.levelSince, p.levelAsked) = (true, p.requestGen, false)
  p.pending = ReadRequest()
  inc p.revision
  state.requestView(k, readAhead)

proc reorder(state: var AppState; k: int) =
  ## Tells `panels[k]`'s reader its layer 0's new order and asks again for
  ## the view, which stays as it is. The tiles in the old order are drawn
  ## until the first one in the new order comes (`drainInbox`), so the plot
  ## never goes blank; each tile names its own traces, so what the pick and
  ## the display header say always matches what is drawn.
  template p: untyped = state.panels[k]
  inc p.requestGen
  p.orderGen = p.requestGen
  p.shown.setLen 0
  p.pending = ReadRequest()
  inc p.revision
  if not state.readers[k].isNil:
    state.readers[k].sortBy(p.orderGen, p.layers[0].order)
  state.requestView(k)

func usable(x: float64): bool {.inline.} = x > 0 and x < Inf

proc settleGain(state: var AppState; k: int; by: CommandOrigin) =
  ## After a change of display, view or tiles of `panels[k]` (`by` whom: a
  ## tile is the data's own): Fixed takes its amplitude from the data shown
  ## when it has none yet (and the settings keep it, for new plots and the
  ## next run, when they wait for one too), and Float takes its level from
  ## the data now in view (keeping the one before when no tile holds any of
  ## it yet).
  template p: untyped = state.panels[k]
  if p.layers.len == 0: return
  template d: untyped = state.panels[k].layers[0].display
  case d.effectiveGain(p.kind)
  of dgFixed:
    # (the record's: not one that stands in for it while it is worked out)
    if not usable(d.fixedClip) and usable(p.level.clip) and not p.relevel:
      d.fixedClip = p.level.clip
      inc p.revision
      # kept for the next run too, as a typed amplitude is
      let clip = d.fixedClip
      if p.role == prAux:
        state.change(by, s):
          if s.aux.display.gain == dgFixed and not usable(s.aux.display.fixedClip):
            s.aux.display.fixedClip = clip
      else:
        state.change(by, s):
          if s.plot.display.gain == dgFixed and not usable(s.plot.display.fixedClip):
            s.plot.display.fixedClip = clip
  of dgFloat:
    var values: seq[float32]
    for i in countdown(state.tiles[k].high, 0): # the newest tile that meets the view
      if values.len == 0:
        state.tiles[k][i].valuesInView(p.view, FloatValues, values)
    if values.len > 0:
      let level = levelOf(values, d.clipPercentile, state.scratch)
      if usable(level.clip):
        p.viewLevel = level
        inc p.revision
  else: discard

proc choose(state: var AppState; path: string) =
  ## Marks `path` as the file the main panel shows (or is opening).
  if state.files.chosen != path:
    state.files.chosen = path
    inc state.files.revision

proc chooseShown(state: var AppState) =
  ## Marks the file the main panel shows as chosen again (an open for it
  ## failed or was cancelled).
  let i = state.shownFile(state.findPanel(MainPanel))
  state.choose(if i >= 0: state.sessions[i].diskPath else: "")

proc watchOpen(state: var AppState) =
  ## Tells the folder's watch which files are open now, or are to be shown
  ## again once they stop changing.
  var paths: seq[string]
  for s in state.sessions:
    let p = s.diskPath
    if not s.gathered and p notin paths: paths.add p # (a gather is no file in a folder)
  for r in state.reopens:
    if r.path notin paths: paths.add r.path
  if paths.len > 0 or not state.watch.isNil: state.folderWatch.watchOpen(paths)

proc closeSession(state: var AppState; i: int; quiet = false; keepLayers = false) =
  ## Takes open file `i` out of every view at once, cancels the jobs that use
  ## it, and closes it once none does (after its close job, on this thread);
  ## `quiet` logs nothing when it is closed. With `keepLayers`, the panels
  ## that showed it keep their layers (display, order, view) for the file
  ## to be shown again, opened anew; they show nothing meanwhile.
  var s = move state.sessions[i]
  state.sessions.delete(i)
  state.dropMoveBases(s.id)
  state.ownHeaders.keepItIf(it.session != s.id)
  state.moveQueue.keepItIf(it != s.id)
  state.leapQueue.keepItIf(it != s.id)
  for job in state.jobs.list:
    if job.state in {jsQueued, jsRunning} and
        (s.path in job.spec.reads or s.path in job.spec.exclusive):
      # A file changing on disk is let go of to be shown again. The reopen
      # the user asked for is that showing: cancelling it and then attaching
      # to the cancelled open would leave the file closed.
      var kept = false
      if keepLayers:
        for o in state.opening:
          if o.job == job.id and o.reopened and not o.unwanted: kept = true
      if not kept:
        if not state.correlate.isNil and state.correlate.job == job.id:
          state.correlateRetired.add state.correlate
          state.correlate = nil
        discard state.jobs.cancel(job.id)
  state.selection.forget(s.id, s.traceIds)
  if not state.inspector.isNil: state.inspector.dropSession(int(s.id))
  # the pilots taken from this file's records: the dialog's preview, and the windows of
  # references (their reads were cancelled with the file's jobs; a late answer is dropped)
  if state.pilotShown.key.startsWith(s.path & "|"):
    inc state.pilotShown.gen
    state.pilotShown = PilotPreview(key: "none", problem: NoFilePilot, gen: state.pilotShown.gen)
  for w in state.refViews.mitems:
    if w.pilot.trace > 0 and w.pilotTrace >= 0 and w.pilotTrace in s:
      w = RefView(id: w.id, refId: w.refId, name: w.name, pilot: w.pilot, pilotTrace: -1,
        note: NoFilePilot, noFile: true, revision: w.revision + 1)
  # the analysis windows of the file: what is being worked out for them stops,
  # and a window waiting for it says why and waits for nothing
  for k in 0 ..< state.plots.len:
    template pw: untyped = state.plots[k]
    let ofFile = pw.traces.len > 0 and pw.traces[0] in s
    if ofFile:
      if not state.analysisReader.isNil: state.analysisReader.cancel(pw.id)
      if not pw.frozen and pw.pilotKey.len > 0:
        # taken against a pilot of this file's records: nothing of it is kept, and
        # the window says there is no file (a frozen one keeps what it showed)
        inc state.plotGen
        pw.asked = state.plotGen
        pw.result = AnalysisResult(view: pw.view, gen: state.plotGen, id: pw.id,
          problem: NoFilePilot)
        pw.pilotKey = ""
        pw.since = state.plotGen
        inc pw.revision
      if pw.waiting:
        pw.waiting = false
        # A window that already has numbers keeps them (a frozen one, as a
        # frozen spectrum window does). One still waiting for its first
        # answer says why.
        if pw.result.gen == 0:
          pw.result.problem = "its file was closed"
        inc pw.revision
  for k in 0 ..< state.spectra.len:
    template sw: untyped = state.spectra[k]
    if sw.traces.len > 0 and sw.traces[0] in s:
      if not state.spectrumReader.isNil: state.spectrumReader.cancel(sw.id)
      if sw.waiting:
        sw.waiting = false
        if sw.spectrum.raw.len == 0:
          sw.spectrum.problem = "its file was closed"
        inc sw.revision
  let joined = state.joinedOf(s.id)
  if joined >= 0: state.joins.delete(joined)
  let positions = state.survey.findTraces(s.id)
  if positions >= 0: discard state.survey.remove(state.survey.layers[positions].id)
  for k in 0 ..< state.panels.len:
    if keepLayers:
      if state.panels[k].layers.anyIt(it.shows(s.id)): state.newSource(k)
    else:
      let before = state.panels[k].layers.len
      state.panels[k].layers.keepItIf(not it.shows(s.id))
      if state.panels[k].layers.len != before:
        state.newSource(k) # the reader lets go of the file, then the close may run
  # Not cancellable: the file must not be released while a job still reads it.
  let job = state.jobs.submit(JobSpec(title: "Close " & s.name, lane: jlInteractive,
    exclusive: @[s.path], cancellable: false), closeWork())
  if not keepLayers and state.files.chosen == s.diskPath and
      state.shownFile(state.findPanel(MainPanel)) < 0:
    state.choose("")
  # A derived view was never the file the user opened. Deleting by its key
  # would forget who opened the file on disk.
  if not keepLayers and not s.derived: state.openedBy.del s.path
  state.closing.add Pending(job: job, path: s.path, session: s, quiet: quiet)
  state.watchOpen()

proc failed(state: var AppState; path: string) =
  ## Notes that `path` of the file list could not be shown.
  if path notin state.files.failed:
    state.files.failed.add path
    inc state.files.revision

func plotsUse(state: AppState; file: SessionId): bool

func spectraUse(state: AppState; file: SessionId): bool =
  ## Whether a spectrum window is of traces of open file `file`: then
  ## showing another file in the plot keeps it open (a frozen one, or one
  ## not yet followed onto the new file).
  let i = state.findSession(file)
  if i < 0: return false
  let s = state.sessions[i]
  for w in state.spectra:
    if w.traces.len > 0 and w.traces[0] in s: return true
  false

proc closeIfUnused(state: var AppState; id: SessionId) =
  ## Closes open file `id` when no panel shows it and no analysis window
  ## uses it. A derived view is closed before its origin.
  if id == NoSession: return
  if state.panels.anyIt(it.layers.anyIt(it.shows(id))): return
  if state.plotsUse(id) or state.spectraUse(id): return
  let i = state.findSession(id)
  if i >= 0:
    if state.sessions[i].gathered: # (temporary: nothing to save)
      let name = state.sessions[i].name
      state.log.add(sevInfo, "receiver gather", "The " & name[0].toLowerAscii & name[1 .. ^1] &
        " was closed.")
    state.closeSession(i, quiet = true)

proc showReplacing(state: var AppState; k: int; file: SessionId; gather: int) =
  ## Shows `gather` of `file` in `panels[k]`, in place of what it showed,
  ## and closes the file it showed when no other panel shows it and no
  ## analysis window uses it (a pilot it correlates against): stepping
  ## through a folder keeps one file open, not every file seen. A derived
  ## view of the same file on disk does not close that file; leaving it
  ## closes the derived view first, then the file on disk.
  let shown = state.shownFile(k)
  let old = if shown >= 0: state.sessions[shown].id else: NoSession
  let oldDisk = if shown >= 0: state.sessions[shown].diskPath else: ""
  let oldDerived = shown >= 0 and state.sessions[shown].derived
  state.show(state.panels[k].id, file, gather)
  if old == NoSession or old == file: return
  let ni = state.findSession(file)
  let newDisk = if ni >= 0: state.sessions[ni].diskPath else: ""
  if newDisk.len > 0 and newDisk == oldDisk:
    if oldDerived: state.closeIfUnused(old)
    return
  if oldDerived:
    state.closeIfUnused(old)
    var origin = NoSession
    for s in state.sessions:
      if not s.derived and s.diskPath == oldDisk: origin = s.id
    state.closeIfUnused(origin)
  else:
    var derived = NoSession
    for s in state.sessions:
      if s.derived and s.diskPath == oldDisk: derived = s.id
    if derived != NoSession: state.closeIfUnused(derived)
    state.closeIfUnused(old)

func gatherOf*(s: Session; trace: int): int =
  ## The index of the gather of `s` that holds trace `trace`; -1 for none.
  var (lo, hi) = (0, s.gathers.high)
  while lo <= hi:
    let mid = (lo + hi) div 2
    let g = s.gathers[mid].traces
    if trace < g.a: hi = mid - 1
    elif trace > g.b: lo = mid + 1
    else: return mid
  -1

func auxPositionOf*(state: AppState; id: int): int =
  ## The position, from 1, of survey-wide trace `id` among the auxiliary traces of its
  ## record in file order (the position an auxiliary mark names); 0 for a seismic trace
  ## or a trace that is in no record.
  let i = state.findTrace(id)
  if i < 0: return 0
  let s = state.sessions[i]
  let local = id - s.base
  let f = s.filePtr
  if f == nil or local notin 0 ..< f[].len or isSeismic(f[].index, local): return 0
  let g = s.gatherOf(local)
  if g < 0: return 0
  for t in max(s.gathers[g].traces.a, 0) .. local:
    if not isSeismic(f[].index, t): inc result

func fileTrace(s: Session; record, trace: int): int =
  ## The index in the file of trace `trace` of SEG-D record `record` (as
  ## parseSEG's diagnostics count them); `trace` itself for a record below
  ## 1 (SEG-Y, the first record) and when the record is not found.
  result = trace
  if record > 0:
    template e: untyped = s.file.index.entries
    var (lo, hi) = (0, e.len) # the first entry of the record: records are in file order
    while lo < hi:
      let mid = (lo + hi) div 2
      if int(e[mid].record) < record: lo = mid + 1 else: hi = mid
    if lo < e.len and int(e[lo].record) == record: result = lo + trace

proc showTrace(state: var AppState; k: int; i: int; trace: int; record = -1) =
  ## Shows the gather of open file `sessions[i]` that holds `trace` (of
  ## SEG-D record `record`) in `panels[k]`, and selects the trace.
  let s = state.sessions[i]
  let trace = fileTrace(s, record, trace)
  let g = gatherOf(s, trace)
  if g < 0:
    state.log.add(sevWarning, s.name, s.name & " has no trace " & $trace & ".")
  else:
    if state.shownFile(k) != i: state.showReplacing(k, s.id, g)
    elif state.panels[k].layers[0].source.gather != g: state.show(state.panels[k].id, s.id, g)
    state.selection.select([s.base + trace], smReplace)

# ---------------------------------------------------------------- linking --

func keysOf(state: AppState; trace: int): (bool, TraceKeys) =
  ## Survey-wide trace `trace`'s keys as a tile of a panel that shows its
  ## file carries them (a copy); false when no tile holds it.
  result = (false, initTraceKeys())
  let i = state.findTrace(trace)
  if i < 0: return
  let t = trace - state.sessions[i].base
  for k in 0 ..< state.panels.len:
    if state.shownFile(k) == i:
      for j in countdown(state.tiles[k].high, 0):
        template tile: untyped = state.tiles[k][j]
        for row in 0 ..< min(tile.traces.len, tile.keys.len):
          if tile.traces[row] == t: return (true, tile.keys[row])

func pointsOfTrace(state: AppState; trace: int): seq[PointRef] =
  ## Where survey-wide trace `trace` was recorded, in every layer: from its
  ## keys as a tile carries them, so that a loaded relation file fills the
  ## stations they lack (`tracePoints`); else as its file's traces layer has
  ## it. None for -1.
  if trace < 0: return
  let (has, keys) = state.keysOf(trace)
  if has: state.survey.tracePoints(trace, keys) else: state.survey.tracePointsOf(trace)

func stationWords(line, point: float64): string =
  ## "line 100, point 105".
  func num(x: float64): string =
    if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 2)
  "line " & num(line) & ", point " & num(point)

func noPointNote(state: AppState): string =
  ## Why the source or receiver of the trace under the plot's pointer is not
  ## lit up on the map; "" when both are, or no trace is hovered.
  template sel: untyped = state.selection
  if sel.hover < 0: return ""
  var found: set[PointRole]
  for p in sel.hoverAt: found.incl p.role
  if found == {prSource, prReceiver}: return ""
  let i = state.findTrace(sel.hover)
  if i < 0: return ""
  let s = state.sessions[i]
  let name = "Trace " & $(sel.hover - s.base + 1)
  var (has, k) = state.keysOf(sel.hover)
  let seismic = if has: k.isSeismic else: s.file.index.isSeismic(sel.hover - s.base)
  if not seismic: return name & " is an auxiliary trace: it has no place on the map."
  let own = state.survey.findTraces(s.id)
  if own < 0:
    return name & " is not on the map yet: the positions of " & s.name & " are being read."
  var surveyFiles, relations = false
  for j in 0 ..< state.survey.layers.len: # by index: `for l in` copies every layer
    template l: untyped = state.survey.layers[j]
    if l.origin == loSurveyFile:
      surveyFiles = true
      if l.relationRuns > 0:
        relations = true
        if has: discard joinStations(k, l.relations[])
  var stations: array[PointRole, Station]
  for r in PointRole:
    stations[r] = if not has: state.survey.layers[own].stationOf(r, sel.hover - s.base)
                  elif r == prSource: Station(line: k.srcLine, point: k.srcPoint, index: k.srcIndex)
                  else: Station(line: k.rcvLine, point: k.rcvPoint, index: k.rcvIndex)
  let missing = {prSource, prReceiver} - found
  let unplaced = if relations: ", and the loaded relation file does not name its record " &
                   "and channel" else: ""
  proc reason(r: PointRole): string =
    let st = stations[r]
    if not st.known: "its header gives neither " & $r & " coordinates nor a " & $r & " station" &
      unplaced
    elif surveyFiles: "no loaded survey file has its " & $r & " station (" &
      stationWords(st.line, st.point) & ")"
    else: "its header gives no " & $r & " coordinates; load the survey's SPS or SEG P1 files " &
      "to place it by its station (" & stationWords(st.line, st.point) & ")"
  if missing.card == 2:
    let (a, b) = (stations[prSource], stations[prReceiver])
    let why = if not (a.known or b.known): "its headers give neither coordinates nor stations" &
                unplaced
              elif a.known and b.known and surveyFiles: "no loaded survey file has its stations " &
                "(source " & stationWords(a.line, a.point) & "; receiver " &
                stationWords(b.line, b.point) & ")"
              elif a.known and b.known: "its headers give no coordinates; load the survey's SPS " &
                "or SEG P1 files to place it by its stations"
              else: reason(prSource) & "; " & reason(prReceiver)
    result = name & " is not on the map: " & why & "."
  else:
    for r in missing:
      result = name & "'s " & $r & " is not on the map: " & reason(r) & "."

func noTraceNote(state: AppState): string =
  ## Why no trace lights up in the plot for the points under the map's
  ## pointer: none of the open files' traces was recorded there, or those
  ## that were are in other records; "" when the plot shows one, or no point
  ## is hovered.
  template sel: untyped = state.selection
  if sel.hoverPoints.len == 0: return ""
  let role = $sel.hoverPoints[0].role
  if sel.hoverTraces.len > 0:
    let (i, traces) = state.shownTraces(state.findPanel(MainPanel))
    if i < 0: return ""
    let base = state.sessions[i].base
    for t in sel.hoverTraces:
      if t - base in traces: return ""
    var records: seq[string]
    var seen: IntSet
    var looked = 0
    for t in sel.hoverTraces:
      if looked < 200 and records.len < 4:
        inc looked
        let j = state.findTrace(t)
        if j >= 0:
          let s = state.sessions[j]
          let g = s.gatherOf(t - s.base)
          if g >= 0 and j * 1_000_000_000 + g notin seen:
            seen.incl j * 1_000_000_000 + g
            let f = s.records[g].record
            records.add (if abs(f) < 1e15: "FFID " & $int64(f) else: "record " & $(g + 1))
    let named = if records.len > 3: records[0 .. 2].join(", ") & ", ..." else: records.join(", ")
    return plural(sel.hoverTraces.len, "trace") & " recorded at this " & role &
      ", none in the record shown" & (if named.len > 0: " (" & named & ")" else: "") & "."
  if state.sessions.len == 0: return "No trace here: no seismic file is open."
  if state.loading.anyIt(it.session != NoSession):
    return "No trace here yet: the open files' positions are being read."
  var stations = false
  for j in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[j]
    if l.origin == loTraces and l.stationCount(sel.hoverPoints[0].role) > 0: stations = true
  if stations: "No trace of the open files was recorded at this " & role & "."
  else: "No trace is matched to this " & role & ": the open files' headers give no " & role &
    " stations."

proc relink(state: var AppState) =
  ## After every change: the hover's links found again once the survey has
  ## changed (a layer came or went: a survey file, an open file's
  ## positions), and the note on them made again when what it says of may
  ## have changed (the hover, the record shown, the survey).
  template sel: untyped = state.selection
  let now: Linked = (state.survey.revision, sel.revision, state.loading.len, sel.activeGather)
  if now == state.linked: return
  if state.survey.revision != state.linked.survey:
    sel.setHoverAt(state.pointsOfTrace(sel.hover))
    var points: seq[PointRef]
    var traces: IntSet
    for p in sel.hoverPoints:
      if state.survey.find(p.layer) >= 0:
        points.add p
        for t in state.survey.tracesAt(p): traces.incl t
    sel.setHoverPoints(points, traces)
  state.hoverNote = if sel.hover >= 0: state.noPointNote() else: state.noTraceNote()
  state.linked = (state.survey.revision, sel.revision, state.loading.len, sel.activeGather)

func stepsText(p: Pipeline): string =
  ## A pipeline's steps and their parameters, as text, to compare (a step
  ## has no `==`): another step or parameter is another text; "" for none.
  for op in p: result.add $op & ";"

proc followInspect(state: var AppState) =
  ## After every change: the traces the Headers window's Trace tab is about
  ## found again when the selection changed, and its reader asked for what
  ## the window has on screen when that is not what it was asked for last
  ## (other traces, another record, their edits or the plot's processing
  ## when they are shown as displayed, their keys after a geometry join
  ## or a station move).
  ## Each file it reads is held first; a
  ## trace of a file that cannot be held (a job needs it to itself) is
  ## answered as busy. With nothing on screen, nothing is read.
  template ins: untyped = state.inspect
  let view = state.settings.headers
  # With traces selected, the tab is about them: the pointer moving (the
  # selection's hover) changes nothing, and costs nothing, however many.
  template sel: untyped = state.selection
  let basis = (sel.selectedRevision, (if sel.anySelected: -1 else: sel.revision),
    view.followPointer)
  if basis != state.chosenFrom:
    state.chosenFrom = basis
    var chosen = chosenTraces(state.selection, view.followPointer, ins.chosen)
    # (those pointed at last stay while their file is open)
    chosen.traces.keepItIf(state.findTrace(it) >= 0)
    if chosen.traces.len == 0: chosen = Chosen()
    if chosen != ins.chosen:
      ins.chosen = chosen
      inc ins.revision
  var want = Asked(parts: ins.parts, record: (NoSession, -1), shown: NoSession)
  let k = state.findPanel(MainPanel)
  let shown = state.shownFile(k)
  if ipRecord in ins.parts and shown >= 0:
    let s = state.sessions[shown]
    let g = state.panels[k].layers[0].source.gather
    if g in 0 ..< s.gathers.len:
      let r = s.file.segdRecordOf(s.gathers[g].traces.a)
      if r >= 0: want.record = (s.id, r)
  want.vendor = (NoSession, -1)
  want.vendorGen = state.vendor.gen
  if ipRecord in ins.parts and shown >= 0:
    let s = state.sessions[shown]
    let g = state.panels[k].layers[0].source.gather
    want.vendor = (s.id, if g in 0 ..< s.gathers.len: s.file.segdRecordOf(s.gathers[g].traces.a)
                         else: -1)
  let traceParts = ins.parts * {ipTraceHeaders, ipTraceSamples}
  if traceParts != {}: want.traces = ins.chosen.traces
  want.tableOf = (NoSession, 0 .. -1)
  if ipTable in ins.parts and shown >= 0:
    let s = state.sessions[shown]
    let g = state.panels[k].layers[0].source.gather
    let scope = if ins.table.scope == tsFile: 0 ..< s.len
                elif g in 0 ..< s.gathers.len: s.gathers[g].traces
                else: 0 .. -1
    want.tableOf = (s.id, scope)
    want.table = ins.table
  want.joins = state.joinReport.serial
  if want.tableOf[0] != NoSession and PositionErrorColumn in want.table.fields:
    want.positions = state.recordQc.revision
  block shownKeys:
    var seen: seq[SessionId] = @[]
    for t in want.traces:
      let i = state.findTrace(t)
      if i >= 0:
        let id = state.sessions[i].id
        if id notin seen:
          seen.add id
          want.keysRev.add state.sessions[i].keysRevision
    if want.tableOf[0] != NoSession and want.tableOf[0] notin seen:
      let i = state.findSession(want.tableOf[0])
      if i >= 0: want.keysRev.add state.sessions[i].keysRevision
  want.displayed = view.asDisplayed and ipTraceSamples in ins.parts
  if want.displayed:
    for t in want.traces:
      want.edits.add state.traceEdits(t)
      let i = state.findTrace(t)
      if i >= 0:
        let s = state.sessions[i]
        let e = state.editsAt(s.path)
        # the own filter the plot runs: the file's, or a rule's on a trace with none, and a
        # trace excluded from the plot's filters (by the file or a rule) runs it instead
        let local = t - s.base
        let listed =
          if s.filePtr != nil:
            state.traceRules.effectiveEdits(s.filePtr[], e, local .. local).own
          else: e.plotFiltersIn(local .. local)
        want.hasOwn.add listed.len > 0
        want.own.add(if listed.len > 0: listed[0].filter else: OwnFilter())
        want.shiftMs.add e.shiftOf(t - s.base)
      else:
        want.hasOwn.add false
        want.own.add OwnFilter()
        want.shiftMs.add 0.0
    if shown >= 0:
      let layer = state.panels[k].layers[0]
      want.shown = state.sessions[shown].id
      let filters = layer.processing.filterPipeline(state.panels[k].layout)
      want.flow = (layer.reversed, stepsText(layer.pipeline) & "|" & stepsText(filters) &
        (if layer.processing.aux: "|aux" else: ""), state.gatherKind(layer))
      want.display = layer.display
      want.around = state.aroundSigOf(k)
  template was: untyped = state.asked
  if want.parts == was.parts and want.traces == was.traces and want.edits == was.edits and
      want.own == was.own and want.hasOwn == was.hasOwn and want.shiftMs == was.shiftMs and
      want.joins == was.joins and want.keysRev == was.keysRev and
      want.positions == was.positions and
      want.displayed == was.displayed and
      want.table == was.table and want.tableOf == was.tableOf and
      want.shown == was.shown and want.record == was.record and
      want.vendor == was.vendor and want.vendorGen == was.vendorGen and
      want.flow == was.flow and want.around == was.around and
      want.display.sameProcessing(was.display, want.flow[2]):
    return
  state.asked = want
  if want.record[0] == NoSession and want.traces.len == 0 and want.tableOf[0] == NoSession and
      want.vendor[0] == NoSession:
    if ins.answer.traces.len > 0 or ins.answer.recordPath.len > 0 or
        ins.answer.vendor.path.len > 0 or
        ins.answer.table.path.len > 0:
      ins.answer = Inspected()
      inc ins.revision
    ins.waiting = false
    # an answer still on its way is of what is no longer on screen: dropped
    state.answerGen = state.inspectGen
    return
  inc state.inspectGen
  var req = InspectRequest(gen: state.inspectGen, headers: ipTraceHeaders in ins.parts,
    samples: ipTraceSamples in ins.parts, vendorGen: want.vendorGen)
  var held: seq[SessionId] # by `req.files`' index; NoSession for a file that could not be held
  proc fileOf(state: var AppState; req: var InspectRequest; held: var seq[SessionId];
      i: int): int =
    ## The index in `req.files` of open file `sessions[i]`, held on first use;
    ## -1 when it cannot be held.
    let s = state.sessions[i]
    result = held.find(s.id)
    if result < 0 and state.jobs.hold(s.path):
      req.files.add InspectFile(file: s.filePtr, path: s.path, session: s.id, size: s.size,
        view: s.correlatedView)
      held.add s.id
      result = held.high
  if want.record[0] != NoSession:
    req.recordAt = state.fileOf(req, held, state.findSession(want.record[0]))
    req.record = want.record[1]
  if want.vendor[0] != NoSession:
    req.vendorAt = state.fileOf(req, held, state.findSession(want.vendor[0]))
    req.vendorRecord = want.vendor[1]
  if want.displayed and shown >= 0:
    let layer = state.panels[k].layers[0]
    req.flow = layer.displayPipeline(state.gatherKind(layer))
    req.filters = layer.processing.filterPipeline(state.panels[k].layout)
    req.filterAux = layer.processing.aux
    req.flowAux = layer.flowReachesAux(state.gatherKind(layer))
    req.around = state.aroundSpecOf(k)
  if want.tableOf[0] != NoSession:
    req.table = TableAsk(at: state.fileOf(req, held, state.findSession(want.tableOf[0])),
      traces: want.tableOf[1], view: want.table, joins: want.joins,
      lengths: state.geometryUnitsOf(state.findSession(want.tableOf[0])).judged,
      angles: state.geometryUnitsOf(state.findSession(want.tableOf[0])).angles,
      positions: want.positions)
    let g = state.recordQc.geometry
    if want.positions != 0 and state.recordQc.key.file == want.tableOf[0] and g.ready:
      (req.table.positionTraces, req.table.positionErrors) = (g.span, g.positionDistance)
  for n, t in want.traces:
    let i = state.findTrace(t)
    if i >= 0:
      let s = state.sessions[i]
      req.traces.add InspectTrace(id: t, at: state.fileOf(req, held, i), trace: t - s.base,
        edits: (if want.displayed: want.edits[n] else: {}),
        own: (if want.displayed and n < want.own.len: want.own[n] else: OwnFilter()),
        hasOwn: want.displayed and n < want.hasOwn.len and want.hasOwn[n],
        shiftMs: (if want.displayed and n < want.shiftMs.len: want.shiftMs[n] else: 0.0),
        displayed: want.displayed and i == shown)
  if not state.inspector.isNil and state.inspector.silentFor >= StallAfter:
    # Stuck in a drive that does not answer: a request that does not need
    # that file is read by a new inspector (the stuck one ends on its own,
    # with its holds, once the drive answers); one that does waits for it.
    let stuck = state.inspector.readingPath
    var needs = false
    for f in req.files:
      if f.path == stuck: needs = true
    if not needs:
      state.inspector.leave()
      state.leftInspectors.add move state.inspector
  if state.inspector.isNil:
    state.inspector = newInspector(state.inbox.poster, state.jobs.holdRelease)
  ins.waiting = true
  state.inspector.ask(req)

proc sayMismatch(state: var AppState; path: string) =
  ## Says once for each file that the project's vendor map does not apply to it.
  if path.len == 0 or path in state.vendor.mismatched: return
  state.vendor.mismatched.add path
  state.log.add(sevWarning, "vendor maps", "The project's vendor map " &
    state.vendor.choice.name & " does not apply to " & path.extractFilename & " (its format, " &
    "revision, manufacturer or serial number is not the one the map says, and a map is never " &
    "forced onto a file it does not match): no vendor field is shown for it.")

proc takeInspected(state: var AppState; m: sink Msg) =
  ## An answer of the Headers window's reader newer than the one shown (the
  ## newest asked or not: while the pointer moves, each answer is a request
  ## behind, and showing it beats waiting).
  if m.inspected.gen > state.answerGen:
    state.answerGen = m.inspected.gen
    if m.inspected.vendor.mismatch: state.sayMismatch(m.inspected.vendor.path)
    for d in m.inspected.traces:
      if d.vendor.mismatch: state.sayMismatch(d.vendor.path)
    state.inspect.answer = move m.inspected
    if state.answerGen >= state.inspectGen: state.inspect.waiting = false
    inc state.inspect.revision
# ------------------------------------------------------------- spectra --

proc spectrumReaderFor(state: var AppState; path: string): lent SpectrumReader =
  ## The spectrum reader, started when first needed; one stuck in a drive
  ## that does not answer is left to end on its own when `path` is another
  ## file (a request of that file waits for it).
  if not state.spectrumReader.isNil and state.spectrumReader.silentFor >= StallAfter and
      state.spectrumReader.readingPath != path:
    state.spectrumReader.leave()
    state.leftSpectrumReaders.add move state.spectrumReader
  if state.spectrumReader.isNil:
    state.spectrumReader = newSpectrumReader(state.inbox.poster, state.jobs.holdRelease)
  state.spectrumReader

proc spectrumAsked*(state: AppState): tuple[path: string; session: int] =
  ## The path and session of the newest spectrum request; ("", -1) when none
  ## was asked, or the reader was never started.
  if state.spectrumReader.isNil: return ("", -1)
  state.spectrumReader.asked

func spectrumFilters(p: Panel): Processing =
  ## The filters a spectrum of `p`'s traces is processed with: its layer
  ## 0's, shown raw or not (the two curves compare), with whether its
  ## auxiliary traces go through them. The spectrum's reader makes them for
  ## the traces' own interval.
  result = p.layers[0].processing
  result.raw = false

func shownKinds*(state: AppState; p: Panel): (int, int) =
  ## The seismic and the auxiliary traces `p` shows: its positions, so as
  ## its reader laid them out (the trace filter, killed traces hidden);
  ## (0, 0) while it is not laid out or shows no file. Reads the file's
  ## index only.
  result = (0, 0)
  if p.layers.len > 0 and p.laidOut and p.shown.len == p.layout.traces:
    let i = state.findSession(p.layers[0].source.file)
    if i >= 0:
      let f = state.sessions[i].filePtr
      for t in p.shown:
        if t in 0 ..< f[].len:
          if isSeismic(f[].index, t): inc result[0] else: inc result[1]

func filterReach*(state: AppState; p: Panel): FilterReach =
  ## Which of the traces `p` shows its filters reach (`Processing.reach`):
  ## `frNoTrace` when they are all auxiliary and the Aux toggle is off.
  if p.layers.len == 0: return frNone
  let (seismic, aux) = state.shownKinds(p)
  p.layers[0].processing.reach(seismic, aux)

func filtersText(pr: Processing): string =
  ## `pr` in words; "" for no filter.
  if pr.hasFilters: pr.describe else: ""

func recordText(s: Session; trace: int): string =
  ## The record trace `trace` (in the file) is in, as the windows name it:
  ## "FFID 151", or "record 3" when its FFID is not known.
  let g = s.gatherOf(trace)
  if g < 0 or g >= s.records.len: ""
  elif abs(s.records[g].record) < 1e15: "FFID " & $int64(s.records[g].record)
  else: "record " & $(g + 1)

func editsStamp(state: AppState; e: FileEdits): int =
  ## What a window compares to see that the edits or the project's trace rules moved: the
  ## file's edits' revision with the rules' revision above it.
  e.revision + (state.rulesRevision shl 32)

func ownKeyOf(e: FileEdits; traces: openArray[int]; rulesRev = 0): string =
  ## The own filters of `traces`, which of them are reversed on their own,
  ## their time shifts, and whether every trace is reversed, as a key: a
  ## change of one asks a spectrum or an analysis again. Reverse-all is one
  ## mark, not a list of every trace.
  if e.allReversed: result.add "all;"
  if rulesRev > 0: result.add "rules:" & $rulesRev & ";" # (a rule's edit is not in `e`)
  for t in traces:
    let (has, f) = e.ownOf(t)
    if has: result.add $t & ":" & $f.place & ":" & $f.spec & ";"
    if e.has(teReversed, t): result.add $t & ":r;"
    if e.has(teExcluded, t): result.add $t & ":e;"
    let ms = e.shiftOf(t)
    if ms != 0.0: result.add $t & ":s:" & $ms & ";"

func pilotKeyOf(e: FileEdits; trace: int): string =
  ## What a pilot taken by a rule depends on in its trace's edits: its own reversal
  ## and its time shift, nothing the plot decides.
  if e.has(teReversed, trace): result.add "r;"
  let ms = e.shiftOf(trace)
  if ms != 0.0: result.add "s:" & $ms & ";"

func spanOf(traces: openArray[int]): Slice[int] =
  ## The smallest range holding `traces` (empty for none).
  if traces.len == 0: return 0 .. -1
  result = traces[0] .. traces[0]
  for t in traces:
    if t < result.a: result.a = t
    if t > result.b: result.b = t

proc effectiveOfTraces(state: AppState; i: int; traces: openArray[int]): EffectiveEdits =
  ## The effective edits (the file's own with the project's rules) of the range that holds
  ## `traces`, file indices of `sessions[i]`: what every graph of them is made from.
  let s = state.sessions[i]
  let span = spanOf(traces)
  if s.filePtr == nil:
    return EffectiveEdits(reversed: state.editsAt(s.path).listIn(teReversed, span),
      own: state.editsAt(s.path).plotFiltersIn(span))
  state.traceRules.effectiveEdits(s.filePtr[], state.editsAt(s.path), span)

proc reversedOf(state: AppState; i: int; traces: openArray[int]): seq[int] =
  ## Those of `traces` effectively reversed (the file's own reversal or a project rule's,
  ## against reverse-all: not both), ascending. The one list every graph flips.
  let eff = state.effectiveOfTraces(i, traces)
  let all = state.editsAt(state.sessions[i].path).allReversed
  for t in traces:
    if (eff.reversed.binarySearch(t) >= 0) != all: result.add t
  result.sort()

func shiftsOfTraces(e: FileEdits; traces: openArray[int]): seq[ShiftEntry] =
  ## The time shifts of `traces`, ascending. Empty when none is shifted.
  if traces.len == 0: return
  let span = spanOf(traces)
  for s in e.shiftsIn(span):
    if s.trace in traces: result.add s

proc ownOfTraces(state: AppState; i: int; traces: openArray[int]): seq[FilterEntry] =
  ## The own filters of `traces` as the readers of the plot's filters need them,
  ## ascending: the file's, or a rule's on a trace with none, and a trace excluded from the
  ## plot's filters (by the file or a rule) has its own run instead of them.
  if traces.len == 0: return
  for f in state.effectiveOfTraces(i, traces).own:
    if f.trace in traces: result.add f

proc pilotOfRecord(s: Session; g: int; rule: PilotRule; e: FileEdits;
    rules: TraceRules): tuple[trace: int;
    record, problem: string] =
  ## The trace of file `s` that `rule` takes from its gather `g` (the record):
  ## its index in the file and the record's name; else a `problem` saying what
  ## the record lacks, or that the trace is killed or marked dead (`e`: the
  ## file's edits; `rules`: the project's). Reads the keys already held, never the file.
  result.trace = -1
  if g notin 0 ..< s.gathers.len:
    result.problem = "There is no record on show."
    return
  let span = s.gathers[g].traces
  result.record = s.recordText(span.a)
  let picked = pilotInSpan(s.filePtr, span, result.record, rule, e, rules)
  result.trace = picked.trace
  result.problem = picked.problem

func killedOf(state: AppState; i: int; e: FileEdits; traces: openArray[int]): seq[int] =
  ## Those of `traces` (file indices of `sessions[i]`) killed in `e` or by a project rule,
  ## in their order. `e` comes from `editsAt`, which finds a file's edits under any of its
  ## paths.
  for t in traces:
    if e.has(teKilled, t) or state.traceKilled(i, t): result.add t

func axisT0Of(state: AppState; k: int): float64 =
  ## The time of sample 0 on the time axis of `panels[k]` (NaN until it is laid out).
  if k >= 0 and state.panels[k].laidOut: state.panels[k].layout.t0Ms else: NaN

proc askSpectrum(state: var AppState; w: int; i: int; traces: seq[int];
    window: (float64, float64); processing: Processing): bool =
  ## Asks the spectrum reader for window `spectra[w]`'s spectrum of
  ## `traces` (indices in open file `sessions[i]`, killed ones left out)
  ## over `window` (ms; NaN: the whole trace); false when the file cannot
  ## be held (a job needs it to itself).
  let s = state.sessions[i]
  if not state.jobs.hold(s.path): return false
  let e = state.editsAt(s.path)
  var killed = state.killedOf(i, e, traces) # (under its key: `keyOf`)
  killed.sort()
  let own = state.ownOfTraces(i, traces)
  let reversed = state.reversedOf(i, traces)
  let shifts = shiftsOfTraces(e, traces)
  inc state.spectrumGen
  template sw: untyped = state.spectra[w]
  let axisT0 = sw.axisT0Ms
  sw.asked = state.spectrumGen
  sw.waiting = true
  sw.killed = killed
  sw.editsSeen = state.editsStamp(e)
  sw.ownKey = ownKeyOf(e, traces, state.rulesRevision)
  sw.filters = filtersText(processing)
  inc sw.asks
  inc sw.revision
  state.spectrumReaderFor(s.path).ask SpectrumAsk(id: sw.id, gen: state.spectrumGen,
    session: int(s.id), file: s.filePtr, view: s.correlatedView, path: s.path, size: s.size,
    traces: traces,
    killed: killed, reversed: reversed, allReversed: e.allReversed, own: own,
    shifts: shifts,
    fromMs: window[0], toMs: window[1], axisT0Ms: axisT0, processing: processing)
  true

func spread(list: var seq[int]; samples: int) =
  ## `list` (ascending) cut to the traces a spectrum takes of traces of
  ## `samples` samples (`spectrumTraces`), spread evenly over it.
  let most = spectrumTraces(samples)
  if list.len > most:
    var kept = newSeq[int]()
    for j in evenly(list.len, most): kept.add list[j]
    list = kept

func liveTraces(state: AppState; k, i: int): (seq[int], SpectrumOf, int) =
  ## What a spectrum that follows the plot is of: the selected traces of the
  ## record `panels[k]` shows (`sessions[i]`), else the traces in its view;
  ## at most what a spectrum takes (`spectrumTraces`), spread evenly;
  ## indices in the file, ascending; and how many were chosen. A selection
  ## in another record is not this record's.
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  var list: seq[int]
  var chosen = soNothing
  if state.selection.anySelected:
    var order: seq[int] = @[]
    if p.shown.len > 0: order = p.shown
    elif p.layers.len > 0:
      let g = p.layers[0].source.gather
      if g in 0 ..< s.gathers.len:
        for t in s.gathers[g].traces: order.add t
    for t in order:
      if s.base + t in state.selection.selected: list.add t
    if list.len > 0: chosen = soSelection
  if list.len == 0 and p.laidOut and p.shown.len == p.layout.traces:
    let vis = visiblePositions(p.layout, p.view)
    for pos in vis: list.add p.shown[pos]
    if list.len > 0: chosen = soVisible
  list.sort()
  let count = list.len
  list.spread(p.layout.samples)
  (list, chosen, count)

proc askAgain(state: var AppState; w: int): bool =
  ## FFT window `spectra[w]` asked again for its traces over its time, with
  ## the filters it has (`processing`); false when its file is not open any
  ## more or cannot be held now.
  template sw: untyped = state.spectra[w]
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i < 0: return false
  let s = state.sessions[i]
  let window = if sw.display.time == stVisible and sw.visibleMs.hi > sw.visibleMs.lo:
                 (sw.visibleMs.lo, sw.visibleMs.hi)
               else: (NaN, NaN)
  var traces: seq[int]
  for t in sw.traces:
    if t in s: traces.add t - s.base
  state.askSpectrum(w, i, traces, window, sw.processing)

func sameFollow(a, b: LiveKey): bool =
  ## Whether two follow keys are the same request. A window whose time is
  ## not a number compares equal to another (both are the whole trace).
  a.session == b.session and a.traces == b.traces and a.processing == b.processing and
    a.killed == b.killed and a.own == b.own and
    (a.window == b.window or (a.window[0].isNaN and b.window[0].isNaN))

func killedNow(state: AppState; sw: SpectrumWindow): (bool, seq[int], int) =
  ## Whether the kills among FFT window `sw`'s traces changed since it
  ## asked (its file's edits moved on); the killed ones now, ascending, and
  ## the edits' revision. Its file not open: unchanged.
  result = (false, @[], sw.editsSeen)
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i >= 0:
    let s = state.sessions[i]
    let e = state.editsAt(s.path)
    if state.editsStamp(e) != sw.editsSeen:
      var traces: seq[int] = @[]
      for t in sw.traces:
        if t in s: traces.add t - s.base
      var killed = state.killedOf(i, e, traces)
      killed.sort()
      result = (killed != sw.killed, killed, state.editsStamp(e))

proc followLive(state: var AppState) =
  ## The live panel, while on screen and not frozen, asked again when what
  ## it is of changed (the traces in view or selected, the record, the
  ## file, the time in view, the filters, a kill, a shown trace's own
  ## filter or reversal, reverse-all). Nothing is asked while it is hidden.
  template live: untyped = state.spectra[0]
  if live.display != state.settings.spectrum.live:
    live.display = state.settings.spectrum.live
    inc live.revision
  if not live.shown or live.frozen: return
  let k = state.findPanel(MainPanel)
  let i = if k >= 0: state.shownFile(k) else: -1
  var key = LiveKey(session: NoSession)
  var chosen = soNothing
  var count = 0
  if i >= 0 and state.panels[k].layers.len > 0:
    template p: untyped = state.panels[k]
    (key.traces, chosen, count) = state.liveTraces(k, i)
    key.session = state.sessions[i].id
    key.window = if live.display.time == stVisible and p.view.timeMs.hi > p.view.timeMs.lo:
                   (p.view.timeMs.lo, p.view.timeMs.hi)
                 else: (NaN, NaN)
    key.processing = spectrumFilters(p)
    let e = state.editsAt(state.sessions[i].path)
    key.killed = state.killedOf(i, e, key.traces)
    key.own = ownKeyOf(e, key.traces, state.rulesRevision)
  if sameFollow(key, state.liveKey): return
  state.liveKey = key
  if key.traces.len == 0:
    # Nothing to show: what is shown goes, and an answer on its way is dropped.
    if not state.spectrumReader.isNil: state.spectrumReader.cancel(LiveSpectrum)
    live.traces.setLen 0
    live.chosen = soNothing
    live.file = ""
    live.record = ""
    live.spectrum = Spectrum()
    live.waiting = false
    live.since = state.spectrumGen + 1 # nothing asked before is taken
    inc live.revision
    return
  let s = state.sessions[i]
  if state.askSpectrum(0, i, key.traces, key.window, key.processing):
    live.chosen = chosen
    live.file = s.name
    live.record = s.recordText(key.traces[0])
    live.traces = key.traces.mapIt(it + s.base)
    live.first = key.traces[0]
    live.chosenCount = count
    live.processing = key.processing
    live.visibleMs = state.panels[k].view.timeMs
    live.axisT0Ms = state.axisT0Of(k)
  else:
    state.liveKey = LiveKey(session: NoSession) # asked again once it can be held

proc stampSpectrum(state: var AppState; w, k, i: int)

proc openSpectrum(state: var AppState; cmd: Command) =
  ## `ckSpectrum`: a new FFT window of `cmd.spectrumTraces` (else the
  ## selected traces) of the panel's file, a snapshot asked for at once.
  let k = state.findPanel(if cmd.spectrumOf == NoPanel: MainPanel else: cmd.spectrumOf)
  let i = if k >= 0: state.shownFile(k) else: -1
  if k < 0:
    state.ignore(cmd, $cmd.spectrumOf & " does not exist")
    return
  if i < 0:
    state.ignore(cmd, "the panel shows no file")
    return
  if state.spectra.len > MaxSpectrumWindows:
    state.ignore(cmd, $MaxSpectrumWindows & " FFT windows are open; close one first")
    return
  let s = state.sessions[i]
  var ids = cmd.spectrumTraces
  var chosen = soTrace
  if ids.len == 0:
    for t in state.selection.selected:
      if t in s: ids.add t
    chosen = soSelection
  var traces: seq[int]
  var outside = 0
  for t in ids:
    if t in s: traces.add t - s.base
    else: inc outside
  traces.sort()
  traces = deduplicate(traces, isSorted = true)
  let count = traces.len
  traces.spread(state.panels[k].layout.samples)
  if traces.len == 0 and ids.len == 0:
    # nothing selected: the window opens saying what to click, and the selection fills it
    template p: untyped = state.panels[k]
    state.spectra.add SpectrumWindow(id: freeSpectrumId(state.spectra),
      display: cmd.spectrumShow, chosen: soNothing, heldOpen: true, file: s.name, panel: p.id,
      visibleMs: p.view.timeMs, axisT0Ms: state.axisT0Of(k), processing: spectrumFilters(p),
      since: state.spectrumGen + 1)
    state.spectra[^1].filters = filtersText(state.spectra[^1].processing)
    state.stampSpectrum(state.spectra.high, k, i)
    state.change(cmd.origin, x):
      x.spectrum.window = cmd.spectrumShow
    return
  if traces.len == 0:
    state.ignore(cmd, "none of the traces is in " & s.name)
    return
  if traces.len > 1 and chosen == soTrace: chosen = soSelection
  template p: untyped = state.panels[k]
  var w = SpectrumWindow(id: freeSpectrumId(state.spectra), display: cmd.spectrumShow,
    chosen: chosen, heldOpen: true, file: s.name, record: s.recordText(traces[0]),
    traces: traces.mapIt(it + s.base), first: traces[0], chosenCount: count,
    visibleMs: p.view.timeMs, axisT0Ms: state.axisT0Of(k), panel: p.id,
    processing: spectrumFilters(p))
  w.filters = filtersText(w.processing)
  state.spectra.add w
  let window = if w.display.time == stVisible and p.view.timeMs.hi > p.view.timeMs.lo:
                 (p.view.timeMs.lo, p.view.timeMs.hi)
               else: (NaN, NaN)
  state.spectra[^1].since = state.spectrumGen + 1 # a closed window's answers are not its
  if not state.askSpectrum(state.spectra.high, i, traces, window, w.processing):
    state.spectra.delete state.spectra.high
    state.ignore(cmd, s.name & " is busy (a job needs it to itself)")
    return
  state.stampSpectrum(state.spectra.high, k, i)
  state.change(cmd.origin, x):
    x.spectrum.window = cmd.spectrumShow
  if outside > 0:
    state.log.add(sevWarning, s.name, $outside & " of the traces given are not in " & s.name &
      ": left out of the spectrum.")

proc followSpectrum(state: var AppState) =
  ## After every change: the live panel follows what it is of
  ## (`followLive`). FFT windows follow with the New plot windows
  ## (`followSpectra`, the same pick). Each window's held cursor stays at
  ## its frequency and on its curve when the spectrum changes or the curves
  ## drawn do (`followCursor`).
  state.followLive()
  for sw in state.spectra.mitems:
    if sw.followCursor(): inc sw.revision

proc showSpectrum(state: var AppState; cmd: Command) =
  ## `ckSpectrumDisplay`: how a window shows its spectrum, and whether it is
  ## frozen. A new time window asks again (an FFT window over the time it
  ## shows); the live panel keeps it for the next run, a new FFT window
  ## starts as the last one changed. Frozen, a window keeps the traces and
  ## the file it shows; unfrozen, it follows the plot at once.
  let w = state.findSpectrum(cmd.spectrum)
  if w < 0:
    state.ignore(cmd, "there is no spectrum window " & $cmd.spectrum)
    return
  template sw: untyped = state.spectra[w]
  let was = sw.display
  if cmd.spectrum == LiveSpectrum:
    if cmd.frozen != sw.frozen:
      sw.frozen = cmd.frozen
      inc sw.freezeApplies
      inc sw.revision
    state.change(cmd.origin, x):
      x.spectrum.live = cmd.spectrumShow
    return # `followSpectrum` asks again
  sw.display = cmd.spectrumShow
  let wasFrozen = sw.frozen
  sw.frozen = cmd.frozen # unfrozen, `followSpectra` follows the plot at once
  if sw.frozen != wasFrozen: inc sw.freezeApplies
  if wasFrozen and not sw.frozen: sw.heldOpen = false
  inc sw.revision
  state.change(cmd.origin, x):
    x.spectrum.window = cmd.spectrumShow
  if was.time != sw.display.time:
    if state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1) < 0:
      state.log.add(sevWarning, "spectrum", "The file of " & sw.title & " is not " &
        "open any more: its spectrum stays over the time it had.")
      return
    discard state.askAgain(w) # the filters it has (frozen or not)

proc closeSpectrum(state: var AppState; cmd: Command) =
  ## `ckCloseSpectrum`: the FFT window goes, its work with it.
  let w = state.findSpectrum(cmd.spectrum)
  if cmd.spectrum == LiveSpectrum:
    state.ignore(cmd, "the live spectrum panel is hidden from the Window menu")
    return
  if w < 0:
    state.ignore(cmd, "there is no FFT window " & $cmd.spectrum)
    return
  if not state.spectrumReader.isNil: state.spectrumReader.cancel(cmd.spectrum)
  state.spectra.delete w
  if state.spectra.len == 1 and not state.spectra[0].shown:
    state.spectrumReader.forget() # no window needs the traces at hand

proc takeSpectrum(state: var AppState; m: sink Msg) =
  ## A spectrum for a window still open, newer than the one it shows (an
  ## older one is stale: dropped); while the live panel follows a pan, each
  ## answer is a request behind, and showing it beats waiting.
  let w = state.findSpectrum(m.spectrum.id)
  if w >= 0 and m.spectrum.gen > state.spectra[w].spectrum.gen and
      m.spectrum.gen >= state.spectra[w].since and m.spectrum.gen <= state.spectra[w].asked:
    template sw: untyped = state.spectra[w]
    sw.waiting = m.spectrum.gen < sw.asked
    let words = m.spectrum.filters
    sw.spectrum = move m.spectrum
    if words.len > 0: sw.filters = words
    inc sw.revision

include stateplots

proc showListedShot(state: var AppState; cmd: Command): bool

proc showPoints(state: var AppState; cmd: Command) =
  ## `ckShowPoints`: the main panel shows the record of the traces recorded
  ## at `cmd.points` (a source's shot record), in the file it shows when it
  ## has some, else in the file that has the first; nothing changes when it
  ## shows one of them already. With `shotPath`, that listed file's record of
  ## the shot (the point's menu chose it).
  let k = state.findPanel(MainPanel)
  if cmd.shotPath.len > 0 and state.showListedShot(cmd): return
  var traces: seq[int]
  for p in cmd.points: traces.add state.survey.tracesAt(p)
  if traces.len == 0:
    if not state.showListedShot(cmd):
      state.ignore(cmd, "no trace of the open files was recorded there")
    return
  let (shown, gather) = state.shownTraces(k)
  var pick = -1
  for t in traces:
    if shown >= 0 and t in state.sessions[shown]:
      if t - state.sessions[shown].base in gather: return # on show already
      if pick < 0 or t < pick: pick = t
  if pick < 0:
    pick = traces[0]
    for t in traces: pick = min(pick, t)
  let i = state.findTrace(pick)
  if i < 0: return
  let s = state.sessions[i]
  let g = s.gatherOf(pick - s.base)
  if g < 0: return
  if state.shownFile(k) != i: state.showReplacing(k, s.id, g)
  else: state.show(MainPanel, s.id, g)

func shotRowsChosen*(state: AppState): lent ShotRows {.inline.} =
  ## The rows chosen in a loaded shot log, from the map or the grid; `log` is -1 for none.
  state.shotRows

func shotIndexOf*(state: AppState; log: int): typeof(state.follow.indexOf(0)) {.inline.} =
  ## The lookup of loaded shot log `log` (by time, station and file number), or nil while it is
  ## not built.
  state.follow.indexOf(log)

func hoveredShotRows*(state: AppState; log: int): seq[int] =
  ## The rows of loaded shot log `log` at the map points under the pointer, each once.
  for p in state.selection.hoverPoints:
    let i = state.survey.find(p.layer)
    if i >= 0 and state.survey.layers[i].origin == loShotLog and
        state.survey.layers[i].shotLog == log:
      for row in state.survey.layers[i].rowsAtPoint(p.point, state.follow.indexOf(log)):
        if row notin result: result.add row

proc showShotTraces(state: var AppState; k: int; found: seq[int]) =
  ## The main panel `k` shows the record that holds the first of survey-wide traces `found`
  ## (ascending); a record on show that holds one of them stays.
  let (shown, gather) = state.shownTraces(k)
  for t in found:
    if shown >= 0 and t in state.sessions[shown] and t - state.sessions[shown].base in gather:
      return
  let i = state.findTrace(found[0])
  let g = if i >= 0: state.sessions[i].gatherOf(found[0] - state.sessions[i].base) else: -1
  if g >= 0:
    if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, g)
    else: state.show(MainPanel, state.sessions[i].id, g)

func shotTraceKey(state: AppState; i, log: int): tuple[session, keys, log, revision: int] =
  ## What a map of the traces of `sessions[i]` against shot log index `log` is for.
  (int(state.sessions[i].id), state.sessions[i].keysRevision, state.shotLogs[log].id,
    state.shotLogs[log].revision)

func shownGather(state: AppState; k: int): tuple[file, gather: int] =
  ## The file (its session id) and the gather panel `k` shows; (-1, -1) for none.
  let i = state.shownFile(k)
  if i < 0: (-1, -1) else: (int(state.sessions[i].id), state.panels[k].layers[0].source.gather)

proc stopShotTraces(state: var AppState) =
  ## Lets go of the map of traces, and of the job that makes one.
  if state.stJob != NoJob: discard state.jobs.cancel(state.stJob)
  state.stJob = NoJob
  state.stSink = nil
  state.stHave = false
  state.stMap = ShotTraceMap()
  state.stWant = -1
  state.stRemoved.setLen 0

proc shotTracesFor(state: var AppState; k, log: int; rows: seq[int]; found: var seq[int];
    removing: bool): string =
  ## The traces (survey-wide, ascending) of the file panel `k` shows that belong to `rows` of
  ## loaded log index `log`, in `found`: by look-up in the map of the file against the log,
  ## which a job makes once (`ShotTraceMap`; until it answers `found` stays empty and the
  ## answer is applied then, `applyShotTraces`). Else why there are none, as a sentence.
  let i = state.shownFile(k)
  if i < 0: return "No file is shown, so no trace was chosen."
  let s = state.sessions[i]
  if s.isSignature: return s.name & " is a signature file: it has no shots to choose."
  let e = state.files.find(s.diskPath)
  if e >= 0 and state.files.entries[e].recordingOf == some(rkReceiverContinuous):
    return s.name & " is a continuous receiver gather: its traces are not shots; " &
      "slice it by the shot log first."
  let key = state.shotTraceKey(i, log)
  if state.stHave and state.stKey == key:
    if state.stMap.unreadable:
      return s.name & " was opened without trace keys, so its traces cannot be told to " &
        "shots; no trace was chosen."
    for t in state.stMap.tracesOfRows(rows): found.add s.base + t
    if found.len == 0 and not removing:
      result = "No trace of " & s.name & " belongs to " &
        (if rows.len == 1: "that shot." else: "those shots.")
  else:
    if state.stHave or (state.stJob != NoJob and state.stKey != key): state.stopShotTraces()
    if state.stJob == NoJob:
      let index = state.follow.indexOf(state.shotLogs[log].id)
      if index == nil: return
      state.stKey = key
      state.stSink = ShotTraceSink()
      state.stJob = state.jobs.submit(traceMapSpec(s.name, s.diskPath),
        traceMapWork(s.filePtr, index, state.shotLogs[log].view.rows.len, state.stSink))
    state.stWant = state.shotRows.revision

proc applyShotTraces(state: var AppState) =
  ## The map of traces is ready: the traces of the rows chosen are selected (those of rows taken
  ## out meanwhile unselected) and shown, when nothing has changed since the click that asked:
  ## the same rows, the same trace selection, the file and the log the map is for. The record
  ## is not changed when the user stepped to another meanwhile.
  let want = state.stWant
  state.stWant = -1
  let removed = state.stRemoved
  state.stRemoved.setLen 0
  if want != state.shotRows.revision or state.shotRows.log < 0: return
  if state.selection.selectedRevision != state.stSelRev: return
  let k = state.findPanel(MainPanel)
  let i = state.shownFile(k)
  let log = state.findShotLog(state.shotRows.log)
  if i < 0 or log < 0 or state.shotTraceKey(i, log) != state.stKey: return
  var found: seq[int]
  var why = ""
  if state.stMap.unreadable:
    why = state.sessions[i].name & " was opened without trace keys, so its traces cannot be " &
      "told to shots; no trace was chosen."
  else:
    var gone: seq[int]
    for r in removed:
      if r notin state.shotRows.rows: gone.add r
    var taken: seq[int]
    for t in state.stMap.tracesOfRows(gone): taken.add state.sessions[i].base + t
    if taken.len > 0: state.selection.select(taken, smRemove)
    for t in state.stMap.tracesOfRows(state.shotRows.rows): found.add state.sessions[i].base + t
    if found.len == 0:
      why = "No trace of " & state.sessions[i].name & " belongs to " &
        (if state.shotRows.rows.len == 1: "that shot." else: "those shots.")
  if found.len > 0:
    state.selection.select(found, smAdd)
    if state.shownGather(k) == state.stShown: state.showShotTraces(k, found)
  elif why.len > 0: state.log.add(sevInfo, "Shot log", why)

proc selectShotRows(state: var AppState; logId: int; wanted: seq[int]; traces: bool;
    mode = smReplace; others = false) =
  ## `ckSelectShotRows`: `wanted` rows of loaded log `logId` become the rows chosen (a replace;
  ## with `mode` add, remove or toggle (their shot's rows in or out), the choice changes by
  ## them), their points on the map selected, and, with `traces`, the traces of the file shown
  ## that belong to those shots, the main panel showing the first. A replace with no row in the
  ## log clears the choice, the points and the traces. `others`: the command selected points of
  ## other layers already, which a replace leaves. A sentence says why, once, when no trace was
  ## chosen.
  let at = state.findShotLog(logId)
  var valid: seq[int]
  if at >= 0:
    let n = state.shotLogs[at].view.rows.len
    for r in wanted.sorted:
      if r in 0 ..< n and (valid.len == 0 or valid[^1] != r): valid.add r
  let was = if state.shotRows.log == logId: state.shotRows.rows else: @[]
  let op = case mode
    of smReplace, smRange: smReplace
    of smAdd: smAdd
    of smRemove: smRemove
    of smToggle: (if valid.len > 0 and valid[0] in was: smRemove else: smAdd)
  var final = valid
  if op == smAdd:
    final = was & valid
    final.sort()
    final = final.deduplicate(isSorted = true)
  elif op == smRemove:
    final = @[]
    for r in was:
      if r notin valid: final.add r
  elif valid.len == 0 and op != smReplace: return
  state.shotRows = ShotRows(log: (if final.len > 0: logId else: -1), rows: final,
    revision: state.shotRows.revision + 1)
  let k = state.findPanel(MainPanel)
  let asked = if op == smReplace: final else: valid
  var found: seq[int]
  var why = ""
  if op == smReplace: state.stRemoved.setLen 0
  if traces and asked.len > 0:
    why = state.shotTracesFor(k, at, asked, found, op == smRemove)
    if state.stWant == state.shotRows.revision: # the map is not ready: its answer settles it
      if op == smRemove: state.stRemoved.add valid
      else: state.stRemoved.keepItIf(it notin valid)
  var points: seq[PointRef]
  let layer = state.survey.findShotLog(logId)
  if layer >= 0:
    template l: untyped = state.survey.layers[layer]
    for p in l.pointsOfRows(asked): points.add PointRef(layer: l.id, role: prSource, point: p)
  case op
  of smReplace:
    if traces or final.len == 0: state.selection.select(found, if others: smAdd else: smReplace)
    state.selection.selectPoints(points, if others: smAdd else: smReplace)
  of smRemove:
    state.selection.selectPoints(points, smRemove)
    if traces: state.selection.select(found, smRemove)
  else:
    state.selection.selectPoints(points, smAdd)
    if traces: state.selection.select(found, smAdd)
  if found.len > 0 and op != smRemove: state.showShotTraces(k, found)
  elif why.len > 0 and found.len == 0: state.log.add(sevInfo, "Shot log", why)
  if state.stWant == state.shotRows.revision:
    state.stSelRev = state.selection.selectedRevision
    state.stShown = state.shownGather(k)

proc mark(state: var AppState; path: string; short, seen: bool) =
  ## Marks the file list's entry of `path`: with `short`, as ending before
  ## its last trace (when the watch finds it steady); with `seen`, as not new.
  let i = state.files.find(path)
  if i >= 0:
    template e: untyped = state.files.entries[i]
    let was = (e.status, e.isNew)
    if short and e.status == fsSteady: e.status = fsShort
    if seen: e.isNew = false
    if (e.status, e.isNew) != was: state.files.changedAt(i)

proc unlink(state: var AppState; path: string) =
  ## `path` no longer shares its edits with the other paths of its file
  ## (it changed on disk, or holds another file now): it keeps a copy of
  ## them, and the others keep theirs.
  let key = state.keyOf(path)
  inc state.editsMoved
  var others: seq[string]
  for p, k in state.editKey:
    if k == key and p != path: others.add p
  if key != path:
    state.editKey.del path
    if key in state.edits: state.edits[path] = state.edits[key]
  elif others.len > 0: # it was the key: the others move to one of theirs
    let next = others[0]
    state.editKey.del next
    if path in state.edits: state.edits[next] = state.edits[path]
    for p in others[1 .. ^1]: state.editKey[p] = next

proc askCorrelateAgain(state: var AppState; path: string)

proc editsChanged(state: var AppState; path: string; step = EditStep(kind: skChange)) =
  ## The panels that show the file at `path` follow its edits: its polarity
  ## reversed or not as a whole, and their view's tiles made again when
  ## `step` changed a trace of the gather they show (any step when it is
  ## `skChange` with no traces: what is remembered came). A step that moved an auxiliary
  ## mark (or any step of that kind, as what is remembered came) asks for the correlated
  ## view again, which is a no-op when the marks it is made with are the same.
  template e: untyped = state.editsAt(path)
  let any = step.kind == skChange and step.traces.len == 0
  for j in 0 ..< state.panels.len:
    let (i, traces) = state.shownTraces(j)
    if i >= 0 and state.keyOf(state.sessions[i].path) == state.keyOf(path):
      template layer: untyped = state.panels[j].layers[0]
      let relevel = any or step.touches(teKilled) or step.filterOn.len > 0 or
        step.filterOff.len > 0 or step.shiftOn.len > 0 or step.shiftOff.len > 0
      if layer.reversed != e.allReversed:
        layer.reversed = e.allReversed
        state.resample(j, relevel = relevel)
      elif any or step.changedIn(traces):
        state.resample(j, relevel = relevel)
  if any or step.auxOn.len > 0 or step.auxOff.len > 0: state.askCorrelateAgain(path)

proc followRules(state: var AppState; docChanged: bool) =
  if docChanged and state.project.dir.len > 0 and not state.project.readOnly:
    state.projectChanged()
  inc state.rulesRevision
  inc state.project.revision
  for j in 0 ..< state.panels.len:
    if state.shownTraces(j)[0] >= 0: state.resample(j, relevel = true)

proc applyRuleEdit(state: var AppState; origin: CommandOrigin;
    edit: proc(value: var TraceRules): KeptFit): EditKept =
  ## Applies `edit` to the rules in effect, and again to the document when
  ## `stores`. The document is never assigned the list in effect.
  let live0 = state.traceRules
  let kept0 = state.project.doc.traceRules
  let on0 = state.ruleOverlay.on
  result = state.editOverlay(origin, knKeep, state.ruleOverlay, state.project.doc.traceRules,
    edit)
  if result.fit != kfSame: state.followRules(result.stored)
  if origin == coWindow and result.fit != kfSame:
    state.pushKept(KeptStep(kind: kuRules, agentEntry: result.agentEntry,
      touchedKept: result.stored, ruleLive0: live0, ruleLive1: state.traceRules,
      ruleKept0: kept0, ruleKept1: state.project.doc.traceRules, ruleOn0: on0,
      ruleOn1: state.ruleOverlay.on))

proc setTraceRules*(state: var AppState; rules: TraceRules; origin: CommandOrigin) =
  ## Replaces the trace rules with `rules` (the list the caller means to keep,
  ## not a copy of what is in effect) and has every panel read its record again.
  ## What a save writes changes only when `stores`. Never reads a file on this thread.
  assertUiThread()
  discard state.applyRuleEdit(origin, proc(value: var TraceRules): KeptFit =
    if value == rules: return kfSame
    value = rules
    kfApplied)

proc detach(state: var AppState; i: int; since: Time) =
  ## `remembered[i]`'s file is not the content its edits were made on any more (rewritten, or
  ## another file under its name since `since`): its edits leave it before anything is shown or
  ## written. Those of a remembered content are parked (given back, with their history, if the
  ## file is confirmed as that content again: `confirm`) and said; edits of no content (kept for
  ## the session only) are set aside as "Clear all edits" does (Ctrl+Z brings them back). Its
  ## other paths, which did not change, keep theirs.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  if state.keyOf(r.path) notin state.edits: return
  if r.content != NoContent and state.recordsOn:
    var shared = false
    for j in 0 ..< state.remembered.len:
      if j != i and state.remembered[j].content == r.content and
          state.keyOf(state.remembered[j].path) == state.keyOf(r.path):
        shared = true
    state.unlink(r.path)
    var e: FileEdits
    if state.edits.pop(state.keyOf(r.path), e):
      let words = keptWords(e.kept)
      let had = not e.kept.isEmpty
      if not shared: state.parked[int64(r.content)] = move e
      if had:
        state.log.add(sevWarning, name, name & " was rewritten (other content since " &
          since.local.format("yyyy-MM-dd HH:mm:ss") & "): the edits made on its earlier " &
          "content (" & words & ") are not applied to it; they stay remembered for that " &
          "content.")
    state.editsChanged(r.path)
  else:
    state.unlink(r.path) # its other paths, a copy, did not change
    if state.edits[state.keyOf(r.path)].clearAll(kind = skSetAside):
      state.log.add(sevWarning, name, name & " changed on disk after its traces were " &
        "edited, so its kills, polarity reversals and trace filters are set aside: by trace " &
        "number they may not fit the traces it holds now. Edit > Undo (Ctrl+Z) brings them " &
        "back.")
      state.editsChanged(r.path)

proc lostRecords(state: var AppState; i: int; why: string) =
  ## What is remembered of `remembered[i]`'s file cannot be read: its edits are for this
  ## session only, and that is said once.
  state.remembered[i].state = rsSession
  if not state.recordsSaid:
    state.recordsSaid = true
    state.log.add(sevWarning, "file memory", "What is remembered about files cannot be read " &
      "now (" & why & "): edits are kept for this session only.")

var lookupWait* = initDuration(seconds = 10)
  ## how long a lookup the program asked for itself is waited for before it is asked again
  ## (UI thread; a test shortens it)

proc askLookup(state: var AppState; i: int) =
  ## Asks the store thread for the lookup of `remembered[i]`'s stamp (its job's ask did not
  ## get an answer in time); asked again after `lookupWait` (`followLookups`).
  template r: untyped = state.remembered[i]
  r.state = rsLookingUp
  r.lookupAt = getMonoTime()
  r.lookup = state.records.send(lookupRequest(state.storeFor(r.path),
    @[LookupItem(path: r.path, stamp: stampOf(r.identity, r.modified))]))
  if r.lookup == NoRequest: state.lostRecords(i, "the store thread has stopped")

proc followLookups(state: var AppState) =
  ## Once a frame: a lookup unanswered for `lookupWait` is asked again, and said.
  for i in 0 ..< state.remembered.len:
    template r: untyped = state.remembered[i]
    if r.state == rsLookingUp and r.lookup != NoRequest and
        getMonoTime() - r.lookupAt >= lookupWait:
      let name = r.path.extractFilename
      state.log.add(sevInfo, name, "What is remembered about " & name & " was not looked up " &
        "in " & $lookupWait.inMilliseconds & " ms: asked again; its edits wait meanwhile.")
      state.askLookup(i)

proc checkAgain(state: var AppState; i: int) =
  ## The check of `remembered[i]`'s file goes on when it stopped: a hash that could not be
  ## taken is taken again, a lookup with no answer is asked again (the file opened again, or
  ## shown again: `ckShowFile`).
  template r: untyped = state.remembered[i]
  if r.state == rsChecking and r.hashJob == NoJob: state.hashFile(i)
  elif r.state == rsLookingUp and r.lookup != NoRequest: state.askLookup(i)

proc identify(state: var AppState; s: Session) =
  ## Finds what is remembered about the file `s` opened (`RecordState`): its stamp read and
  ## looked up on a job (`identifyWork`), its edits refused until that is decided. A file
  ## identified before in this run and the same since (its size and time) is known already
  ## (one whose check could not read it is checked again). One that changed loses the edits
  ## made on it first (`detach`). A derived view is not a file on disk: its origin was
  ## identified when it was opened.
  if s.derived: return
  var i = state.rememberedAt(s.path)
  if i >= 0 and state.remembered[i].size == s.size and
      state.remembered[i].openModified == s.modified:
    template r: untyped = state.remembered[i]
    r.opened = getTime()
    if r.state in {rsNew, rsConfirmed} and state.recordsOn and r.job == NoJob:
      # the same size and time: its first and last bytes may still be others (a rewrite that
      # kept both), so they are read again, its edits waiting for a moment (`takeIdentified`)
      r.verifying = true
      r.job = state.jobs.submit(JobSpec(title: "Look up what is remembered about " & s.name,
        lane: jlInteractive), identifyWork(s.path, state.recordsAccess, state.inbox.poster,
        lookUp = false)) # (the stamp alone: no wait for the records database)
      state.memoryWork.add r.job
    else: state.checkAgain(i)
    return
  if i < 0:
    state.remembered.add Remembered(path: s.path)
    i = state.remembered.high
  else:
    state.detach(i, s.modified)
    for j in [state.remembered[i].job, state.remembered[i].hashJob]:
      if j != NoJob: discard state.jobs.cancel(j)
  state.remembered.replaceAt i, Remembered(path: s.path, size: s.size,
    openModified: s.modified, modified: s.modified, opened: getTime(),
    identity: FileIdentity(size: s.size), state: rsReading)
  template r: untyped = state.remembered[i]
  if not state.recordsOn:
    if state.records.isNone: r.state = rsSession
    else: state.lostRecords(i, state.recordsWhy)
    return
  r.job = state.jobs.submit(JobSpec(title: "Look up what is remembered about " & s.name,
    lane: jlInteractive), identifyWork(s.path, state.recordsAccess, state.inbox.poster))
  state.memoryWork.add r.job

proc link(state: var AppState; i, j: int) =
  ## `remembered[i]`'s file is `remembered[j]`'s, opened under another path
  ## (a copy, a link): from now on their paths share one `FileEdits`, the
  ## edits of both kept (`merge`), and one content.
  let key = state.keyOf(state.remembered[j].path)
  let was = state.keyOf(state.remembered[i].path)
  if key == was: return
  var moved = @[was]
  for p, k in state.editKey:
    if k == was: moved.add p
  var mine: FileEdits
  inc state.editsMoved
  if state.edits.pop(was, mine) and (mine.steps != (0, 0) or not mine.kept.isEmpty):
    state.edits.mgetOrPut(key, FileEdits()).merge(move mine)
  for p in moved: state.editKey[p] = key
  state.editKey.del key
  let c = if state.remembered[j].content != NoContent: state.remembered[j].content
          else: state.remembered[i].content
  if c != NoContent:
    let now = nsOf(getTime())
    var seen: seq[WriteOp] = @[]
    for x in state.remembered.mitems:
      if state.keyOf(x.path) == key and x.state in {rsNew, rsConfirmed}:
        if x.content != c: # bound now: seen here, so its stamp confirms it next time
          seen.add sightingOp(c, x.path, x.path.extractFilename, nsOf(x.modified), now)
        (x.content, x.state) = (c, rsConfirmed)
    if seen.len > 0 and state.recordsOn: discard state.sendRecords(seen, rwOther, c)
  let (a, b) = (state.remembered[j].path.extractFilename,
    state.remembered[i].path.extractFilename)
  state.log.add(sevInfo, b, b & " holds what " & a & " holds (a copy or a link of it, " &
    "opened under two paths): they share their kills and polarity reversals now, and " &
    "they are remembered once, for both.")
  state.editsChanged(state.remembered[j].path)

proc linkSame(state: var AppState; i: int) =
  ## Links `remembered[i]`'s file to another path opened this run that holds the same
  ## content (`link`): bound to the same content, or of the same hash of every byte. Two of
  ## one size and ends whose content is not known to be one (neither bound to it) are hashed
  ## to tell: their size, ends and time agreeing is not enough to give one's edits to the
  ## other. Two files bound to two contents are never linked.
  template r: untyped = state.remembered[i]
  if r.state notin {rsNew, rsConfirmed}: return
  for j in 0 ..< state.remembered.len:
    template o: untyped = state.remembered[j]
    if j != i and o.state in {rsNew, rsConfirmed} and o.identity.size == r.identity.size and
        o.identity.quick == r.identity.quick and state.keyOf(o.path) != state.keyOf(r.path):
      let one = r.content == NoContent or o.content == NoContent or r.content == o.content
      let same = (r.content != NoContent and r.content == o.content) or
        (r.identity.fullKnown and o.identity.fullKnown and r.identity.full == o.identity.full)
      if one and same: state.link(i, j)
      elif one and not (r.identity.fullKnown and o.identity.fullKnown):
        state.hashFile(i)
        state.hashFile(j)

proc sayEarlier(state: var AppState; path: string; c: FileRecord) =
  ## An earlier output of `path`'s name, whose edits are not this file's:
  ## listed with the file, and said once.
  let name = path.extractFilename
  var list = state.earlier.getOrDefault(path)
  var known = false
  for x in list:
    if x.doc == c.doc: known = true
  if not known:
    list.add c
    state.earlier[path] = list
  if c.doc notin state.earlierSaid and not c.edits.isEmpty:
    state.earlierSaid.incl c.doc
    state.log.add(sevWarning, name, name & " is not the file your edits were made on " &
      "(output again since " & (if c.opened != Time(): c.opened.local.format(
      "yyyy-MM-dd HH:mm") else: "it was last opened") & ": other contents): its " &
      keptWords(c.edits) & " are not applied. They are kept as an earlier output of " & name &
      ", to look at, apply or forget (Project > Project...).")

proc sayUnconfirmed(state: var AppState; i: int; c: FileRecord) =
  ## Edits that may be `remembered[i]`'s file's but that nothing proves were made on its
  ## content (set apart, or of a content of its size and ends that no hash tells from it):
  ## nothing of them is applied. They are listed with the earlier outputs, to apply or to
  ## forget, and said once. Edits that are the file's own already are not offered again.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  if c.edits == state.editsAt(r.path).kept: return
  var list = state.earlier.getOrDefault(r.path)
  for x in list:
    if x.doc == c.doc: return
  list.add c
  state.earlier[r.path] = list
  state.log.add(sevWarning, name, name & ": the edits made on " &
    (if c.opened != Time(): c.opened.local.format("yyyy-MM-dd HH:mm") else: "an earlier day") &
    " (" & keptWords(c.edits) & ") are not confirmed as made on this file's content: " &
    "they are kept apart (Project window: Apply or Forget).")

proc sayEarlierNew(state: var AppState; path: string; c: FileRecord; own: EditLists) =
  ## `sayEarlier`, unless the edits of `c` are on the file already (`own`:
  ## applied with "Apply them to this file", or the same made again): those
  ## are no earlier output's to say.
  if c.edits.isEmpty or not c.edits.minus(own).isEmpty: state.sayEarlier(path, c)

proc offer(state: var AppState; i: int; unconfirmed: seq[ContentRow] = @[]) =
  ## Says and lists, once what is remembered of `remembered[i]`'s file is decided, the edits
  ## that may be its own but that nothing proves are: other contents with edits seen at its
  ## path (earlier outputs of its name), edit sets set apart there, and the contents of its
  ## size and ends that no hash tells (`unconfirmed`). None is applied but by the user
  ## (Project window: Apply or Forget, `earlierOf`).
  template r: untyped = state.remembered[i]
  var list: seq[FileRecord] = @[]
  for o in r.offers:
    var problems: seq[string] = @[]
    var outside = 0
    let l = readLists(o.lists, problems, high(int), outside)
    if not l.isEmpty:
      list.add FileRecord(doc: (if o.kind == okApart: apartKey(o.apartId)
        else: recordKey(o.contentId)), name: o.name, path: r.path,
        opened: timeOfNs(o.madeAt), modified: timeOfNs(o.modified), edits: l,
        traces: int(o.traces), unconfirmed: o.kind == okApart,
        identity: FileIdentity(size: o.size, quick: o.quick.get(0)))
  for c in unconfirmed:
    if c.edits.isSome:
      var problems: seq[string] = @[]
      var outside = 0
      let l = c.edits.get.toEditLists(problems, high(int), outside)
      if not l.isEmpty:
        list.add FileRecord(doc: recordKey(c.id), path: r.path, edits: l,
          opened: timeOfNs(c.edits.get.changedAt), traces: int(c.traces), unconfirmed: true,
          identity: FileIdentity(size: c.size, quick: c.quick))
  r.offers.setLen 0
  for c in list:
    if c.unconfirmed: state.sayUnconfirmed(i, c)
    else: state.sayEarlierNew(r.path, c, state.editsAt(r.path).kept)

func earlierOf*(state: AppState; path: string): seq[FileRecord] =
  ## What is remembered about earlier outputs of the name of open file
  ## `path`: other files, whose edits are not its own.
  state.earlier.getOrDefault(path)

func replaceCounts*(state: AppState; path: string; l: EditLists): tuple[given, takenOff: int] =
  ## What making the edits of open file `path` those of `l` does: how many
  ## edits it gives and how many it takes off (`FileEdits.setTo`).
  (l.minus(state.editsAt(path).shown).count,
    state.editsAt(path).shown.minus(l).count)

func editsChecking*(state: AppState; path: string): bool =
  ## Whether the edits of open file `path` wait for what is remembered of it to be decided
  ## (`rsReading`, `rsLookingUp`, `rsChecking`): edits are refused meanwhile, and no remembered
  ## edit is shown.
  let i = state.rememberedAt(path)
  i >= 0 and (state.remembered[i].state in {rsReading, rsLookingUp, rsChecking} or
    state.remembered[i].verifying)

proc checkingWords*(state: AppState; path: string): string =
  ## What the edits of open file `path` wait for, in words; "" when they wait for nothing.
  let i = state.rememberedAt(path)
  if i < 0: return ""
  let r = state.remembered[i]
  let name = r.path.extractFilename
  if r.verifying:
    return name & " is being checked: viewSEG is reading its first and last bytes again"
  case r.state
  of rsReading, rsLookingUp:
    result = name & " is being checked: viewSEG is reading its first and last bytes and " &
      "looking up what is remembered of it"
  of rsChecking:
    if r.hashWhy.len > 0:
      result = name & " cannot be checked: " & r.hashWhy & " (open it again to check again)"
    else:
      var done = ""
      if r.hashJob != NoJob:
        let info = state.jobs.info(r.hashJob)
        if info.isSome and info.get.progress.total > 0:
          done = " (" & $(info.get.progress.done * 100 div info.get.progress.total) & " %)"
      result = name & " is being checked" & done & ": its whole content is compared with " &
        "the files remembered of its size and first and last bytes"
  else: result = ""

proc refusesEdits(state: var AppState; cmd: Command; path: string): bool =
  ## Refuses, with words, an edit of the open file at `path` while what is remembered of it is
  ## not decided (`editsChecking`): an edit made on a base that may still change is never right.
  let words = state.checkingWords(path)
  result = words.len > 0
  if result: state.ignore(cmd, "its edits wait: " & words)

proc storeTreat(state: var AppState; c: ContentId; path: string)

proc confirm(state: var AppState; i: int; row: ContentRow) =
  ## `remembered[i]`'s file is the content of `row`: bound to it, its edits and what it is
  ## treated as brought back in the same step that lets it be edited (a content another path
  ## of this run shows already shares that path's edits instead; one parked when its file was
  ## rewritten comes back with its history), and seen now at its path.
  template r: untyped = state.remembered[i]
  let name = r.path.extractFilename
  (r.state, r.content, r.hashWhy) = (rsConfirmed, row.id, "")
  r.candidates.setLen 0
  if row.full.isSome and not r.identity.fullKnown:
    (r.identity.full, r.identity.fullKnown) = (row.full.get, true)
  var other = -1
  for j in 0 ..< state.remembered.len:
    if j != i and other < 0 and state.remembered[j].state == rsConfirmed and
        state.remembered[j].content == row.id:
      other = j
  var theirs = EditLists()
  var unreadable = false
  if row.edits.isSome:
    # (read here, on the UI thread: a row of 3.3 MB, a million kills scattered, took 47 ms)
    var problems: seq[string] = @[]
    var outside = 0
    theirs = row.edits.get.toEditLists(problems, high(int), outside)
    unreadable = problems.len > 0
    if unreadable:
      state.log.add(sevWarning, name, "What is remembered about " & name & " cannot all be " &
        "read (" & problems[0] & "): what could be read is shown; its edits are kept for " &
        "this session only, and what is remembered is left as it is.")
  let revision = if row.edits.isSome: row.edits.get.revision else: 0'i64
  if other >= 0:
    state.link(i, other)
  else:
    let key = state.keyOf(r.path)
    var e = FileEdits()
    let back = state.parked.pop(int64(row.id), e)
    if not back:
      discard state.edits.pop(key, e) # (none: an edit waits until this is decided)
      e.remembered(theirs)
    var b = state.bound.getOrDefault(int64(row.id), Bound(savedRev: -1))
    if back and b.revision != revision: e.adopt(merged(b.base, e.kept, theirs))
    (b.revision, b.base, b.unreadable) = (revision, theirs, unreadable)
    b.extra = if row.edits.isSome: row.edits.get.extra else: ""
    b.savedRev = if e.kept == theirs: e.keptRevision else: -1
    state.edits[key] = move e
    state.bound[int64(row.id)] = b
    if back:
      state.log.add(sevInfo, name, name & " holds again the content its edits were made on: " &
        "they are back, with their history (Edit > Undo): " &
        keptWords(state.edits[key].kept) & ".")
    elif not theirs.isEmpty:
      var said = name & ": " & keptWords(theirs) & ", as you left it"
      if row.edits.get.changedAt > 0:
        said.add " (" & timeOfNs(row.edits.get.changedAt).local.format("yyyy-MM-dd HH:mm") & ")"
      state.log.add(sevInfo, name, said & ". The file itself holds none of it.")
  state.loadTreat(r.path, row.treatOf)
  let now = nsOf(getTime())
  var ops = @[sightingOp(row.id, r.path, name, nsOf(r.modified), now),
    touchOp(@[row.id], now, opened = true)]
  if row.full.isNone and r.identity.fullKnown: ops.add fullOp(row.id, r.identity.full)
  discard state.sendRecords(ops, rwOther, row.id, r.path)
  if not r.identity.fullKnown: state.hashFile(i) # (its content gains its hash)
  if state.treatParts.getOrDefault(r.path) != {}: state.storeTreat(row.id, r.path)
  state.editsChanged(r.path)

proc becomeNew(state: var AppState; i: int) =
  ## No content remembered is `remembered[i]`'s file's: it may be edited, nothing it is
  ## treated as comes from what is remembered, and its content is made at its first kept edit
  ## or choice (`makeContent`).
  template r: untyped = state.remembered[i]
  (r.state, r.content, r.hashWhy) = (rsNew, NoContent, "")
  r.candidates.setLen 0
  state.loadTreat(r.path, TreatAs())
  state.linkSame(i)
  if state.remembered[i].state == rsNew and
      (state.treatParts.getOrDefault(r.path) != {} or not state.editsAt(r.path).kept.isEmpty):
    state.makeContent(i)

proc takeLookup(state: var AppState; i: int; l: Lookup) =
  ## What the records database holds of `remembered[i]`'s stamp decides where it stands: the
  ## one content the stamp confirms is its own (`confirm`); with no content of its size and
  ## ends it is new (`becomeNew`); with such contents and none confirmed, it is checked by the
  ## hash of every byte, its edits waiting (`rsChecking`).
  template r: untyped = state.remembered[i]
  r.offers = l.offers
  let mine = confirmedOf(l)
  if mine.isSome:
    for c in l.contents:
      if c.id == mine.get: state.confirm(i, c)
    state.offer(i)
  elif l.contents.len == 0:
    state.becomeNew(i)
    state.offer(i)
  else:
    (r.state, r.candidates) = (rsChecking, l.contents)
    state.hashFile(i)

proc takeIdentified(state: var AppState; m: sink Msg) =
  ## A file's stamp and what the records database holds of it (`takeLookup`); when the
  ## database did not answer the job in time, it is asked again and the file waits
  ## (`rsLookingUp`).
  var i = state.rememberedAt(m.identPath)
  if i < 0 or state.remembered[i].job != m.job: return
  template r: untyped = state.remembered[i]
  r.job = NoJob
  if r.verifying:
    r.verifying = false
    if m.identity.size == r.identity.size and m.identity.quick == r.identity.quick and
        m.identModified == r.modified:
      if r.state == rsConfirmed:
        discard state.sendRecords(@[touchOp(@[r.content], nsOf(getTime()), opened = true)],
          rwOther, r.content, r.path)
      return
    # rewritten keeping its size and time: another content, looked up now
    state.detach(i, m.identModified)
    let was = state.remembered[i]
    state.remembered.replaceAt i, Remembered(path: was.path, size: was.size,
      openModified: was.openModified, opened: was.opened, state: rsReading,
      identity: m.identity, modified: m.identModified)
    state.askLookup(i)
    return
  (r.identity, r.modified, r.state) = (m.identity, m.identModified, rsLookingUp)
  case m.identAnswer.kind
  of akOk:
    if m.identAnswer.lookups.len == 1: state.takeLookup(i, m.identAnswer.lookups[0])
    else: state.lostRecords(i, "the records database gave no answer")
  of akTimeout: state.askLookup(i)
  else: state.lostRecords(i, m.identAnswer.why)

proc reidentify(state: var AppState; path: string) =
  ## Reads the stamp of the open file at `path` again (it changed while it was hashed).
  for k in 0 ..< state.sessions.len:
    if not state.sessions[k].derived and state.sessions[k].diskPath == path:
      let i = state.rememberedAt(path)
      if i >= 0: state.remembered[i].openModified = Time() # (not the same any more)
      state.identify(state.sessions[k])
      return

proc takeHashed(state: var AppState; m: sink Msg) =
  ## The hash of every byte of a file. Being checked, it decides: the content it is is
  ## confirmed; none, and the file is new, said when a content of its size and ends had
  ## edits (those stay that content's), and the contents no hash tells are offered. Bound to a
  ## content without the hash, the content gains it.
  let i = state.rememberedAt(m.hashedPath)
  if i < 0 or state.remembered[i].hashJob != m.job: return
  template r: untyped = state.remembered[i]
  r.hashJob = NoJob
  if m.hashChanged:
    if r.state == rsChecking: state.reidentify(r.path) # back to reading its stamp
    return
  if m.hashed.size != r.identity.size or m.hashed.quick != r.identity.quick:
    return # another file under this name since
  r.identity = m.hashed
  case r.state
  of rsChecking:
    let candidates = r.candidates
    var at = -1
    for j, c in candidates:
      if at < 0 and c.full.isSome and c.full.get == r.identity.full: at = j
    if at >= 0:
      state.confirm(i, candidates[at])
      state.offer(i, candidates.filterIt(it.full.isNone and it.id != candidates[at].id))
    else:
      let name = r.path.extractFilename
      if candidates.anyIt(it.full.isSome and (it.edits.isSome or it.treatOf.isSet)):
        state.log.add(sevWarning, name, name & " holds other content than the file its " &
          "edits were made on (the same size and first and last 64 KiB, but not every byte): " &
          "those edits are not applied; they stay remembered for that content.")
      state.becomeNew(i)
      state.offer(i, candidates.filterIt(it.full.isNone))
  of rsConfirmed:
    discard state.sendRecords(@[fullOp(r.content, r.identity.full)], rwOther, r.content,
      r.path)
    state.linkSame(i)
  of rsNew:
    state.linkSame(i)
    if state.remembered[i].state == rsNew and not state.editsAt(r.path).kept.isEmpty:
      state.makeContent(i) # it waited for the hash (another file has its size and ends)
  else: discard

proc endMemoryWork(state: var AppState; job: JobInfo): bool =
  ## Says how a job of what is remembered ended (quietly when it did);
  ## true when `job` was one.
  let w = state.memoryWork.find(job.id)
  if w >= 0: state.memoryWork.delete(w)
  var ended = ""
  for path, j in state.treatJobs:
    if j == job.id: ended = path
  if ended.len > 0: # (one that ended without its message: the next choice looks again)
    state.treatJobs.del ended
    let name = ended.extractFilename
    if job.state == jsFailed:
      state.log.add(sevWarning, name, "What " & name & " is treated as is kept for this " &
        "session only: " & job.error & ".")
    elif job.state == jsCancelled:
      state.log.add(sevWarning, name, "The choice for " & name & " is kept for this session " &
        "only: its look-up was stopped.")
  for r in state.remembered.mitems:
    let name = r.path.extractFilename
    if job.id == r.job:
      r.job = NoJob
      if job.state != jsDone and r.state == rsReading:
        r.state = rsSession
        state.log.add(sevWarning, name, "What is remembered about " & name & " cannot be " &
          "looked up: " & (if job.state == jsFailed: job.error else: "it was stopped") &
          ". Its edits are kept for this session only, until it is opened again.")
      return true
    if job.id == r.hashJob:
      r.hashJob = NoJob
      if job.state != jsDone and r.state == rsChecking:
        # (a file that changed is a message of its own, `hashChanged`: never a failure)
        r.hashWhy = if job.state == jsFailed: job.error else: "it was stopped"
        state.log.add(sevWarning, name, name & " cannot be checked against what is " &
          "remembered (" & r.hashWhy & "): its edits wait; show it again to check again.")
      elif job.state == jsFailed:
        state.log.add(sevInfo, name, name & " could not be read whole to confirm what it " &
          "holds (" & job.error & "); it is known by its first and last bytes.")
      return true
  if w >= 0: return true # its message came: said then
  if job.id in state.memoryLooks:
    if state.memoryLooks.len > 0 and job.id == state.memoryLooks[^1] and job.state != jsDone:
      # it ended without a word of some folders (failed): they are not
      # looked at, so never taken as gone
      for r in state.memoryList.records.mitems:
        if r.looking: (r.looking, r.unreached) = (false, true)
      inc state.memoryList.revision
    return true
  if job.id == state.memoryJob:
    state.memoryJob = NoJob
    state.memoryList.listing = false
    if job.state == jsFailed:
      state.memoryList.problems.add "what is remembered cannot be read: " & job.error
    inc state.memoryList.revision
    return true
  for j, x in state.editImports:
    if x.job == job.id:
      if job.state == jsFailed:
        state.log.add(sevError, "edits", "Cannot import the edits: " & job.error & ".")
      if job.state != jsDone: state.editImports.delete j # its message never comes
      return true
  let x = state.exports.find(job.id)
  if x >= 0:
    state.exports.delete(x)
    if job.state == jsFailed:
      state.log.add(sevError, "edits", "Cannot export the edits: " & job.error & ".")
    return true
  false

proc exportEdits(state: var AppState; cmd: Command) =
  ## `ckExportEdits`: the edits kept of the file `cmd.panel` shows (what
  ## its memory holds: an agent's edits, for the session only, are left
  ## out, and said), written to `cmd.listPath` (CSV when it ends in
  ## `.csv`, else NIF) by a job that adds each trace's record and channel
  ## from the keys, then the disk thread.
  let k = state.findPanel(cmd.panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
    return
  if state.refusedWrite(cmd, cmd.listPath): return
  var s = state.sessions[i]
  if s.derived:
    var oi = -1
    for j, x in state.sessions:
      if not x.derived and x.diskPath == s.diskPath: oi = j
    if oi < 0:
      state.ignore(cmd, "the file on disk is not open")
      return
    s = state.sessions[oi]
  let disk = s.diskPath
  template e: untyped = state.editsAt(disk)
  # What is kept, as the next run shows it: an export is handed on and
  # outlives the session, which an agent's edit does not.
  var r = FileRecord(name: s.name, path: disk, opened: getTime(), modified: s.modified,
    edits: e.kept)
  let left = e.shown.minus(e.kept).count
  let hidden = e.kept.minus(e.shown).count
  if left > 0 or hidden > 0:
    var said = "The export of the edits of " & s.name
    if left > 0:
      said.add " leaves out " & plural(left, "edit") & " shown for this session only " &
        "(made through agent control: not remembered; make them yourself to keep them)"
    if hidden > 0:
      said.add (if left > 0: ", and" else: "") & " holds " & plural(hidden, "remembered edit") &
        " that agent control hid for this session"
    state.log.add(sevInfo, s.name, said & ".")
  let at = state.rememberedAt(disk)
  if at >= 0 and state.remembered[at].state notin {rsReading, rsSession}:
    r.identity = state.remembered[at].identity
  else: r.identity.size = s.size
  state.exports.add state.jobs.submit(JobSpec(title: "Export the edits of " & s.name,
    lane: jlInteractive, reads: @[disk]), exportEditsWork(s.filePtr, r, cmd.listPath,
    state.inbox.poster))

proc takeEditsList(state: var AppState; m: sink Msg) =
  ## An export's text, handed to the disk thread.
  state.diskIo.replace(m.listDest, move m.listText, "the edits of " & m.listName,
    done = "The edits of " & m.listName & " are written in " & m.listDest & ".")

proc applyOffer(state: var AppState; cmd: Command; path: string; c: FileRecord) =
  ## Applies the edits of an offer (`earlierOf`) to the open file at `path` as one step (Undo
  ## takes it back): with `cmd.replaceEdits` they become the file's edits (`setTo`: edits
  ## nothing proved were made on this content, as the user left them), else they are added
  ## (`takeIn`: an earlier output's).
  let target = path.extractFilename
  let label = "the edits made on " & (if c.name.len > 0: c.name else: target) & " on " &
    (if c.opened == Time(): "an earlier day" else: c.opened.local.format("yyyy-MM-dd HH:mm"))
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let given = c.edits.minus(e.shown).count
  let takenOff = e.shown.minus(c.edits).count
  let n = if cmd.replaceEdits: e.setTo(c.edits, label, keeps(cmd.origin))
          else: e.takeIn(c.edits, label, keeps(cmd.origin))
  if n == 0:
    state.log.add(sevInfo, "edits", "The edits of " & label & " were on " & target & " already.")
  else:
    state.log.add(sevInfo, target, (if cmd.replaceEdits: target & "'s edits became " & label &
      ": " & plural(given, "edit") & " given, " & plural(takenOff, "edit") &
      " taken off. Edit > Undo takes it back." else: e.undoText.capitalizeAscii & "."))
    state.editsChanged(path, e.nextUndo)

proc importEdits(state: var AppState; cmd: Command) =
  ## `ckImportEdits`: reads and takes apart `cmd.listPath` on a job
  ## (`importEditsWork`), for the file `cmd.panel` shows (`takeImported`); a `listPath` that is
  ## the key of an offer of that file (`earlierOf`) applies the offer's edits (`applyOffer`).
  ## Refused while the file's edits wait (`refusesEdits`).
  let k = state.findPanel(cmd.panel)
  if k < 0 or state.shownFile(k) < 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
  elif cmd.listPath.len == 0: state.ignore(cmd, "no file was named")
  else:
    let path = state.sessions[state.shownFile(k)].diskPath
    if state.refusesEdits(cmd, path): return
    for c in state.earlier.getOrDefault(path):
      if c.doc == cmd.listPath:
        state.applyOffer(cmd, path, c)
        return
    let job = state.jobs.submit(JobSpec(title: "Import the edits in " &
      cmd.listPath.extractFilename, lane: jlInteractive), importEditsWork(cmd.listPath,
      state.sessions[state.shownFile(k)].len, state.inbox.poster))
    state.editImports.add (job, path, cmd.origin, cmd.replaceEdits, "")

proc takeImported(state: var AppState; m: sink Msg) =
  ## A file's list a job read: its edits added to those of the file it was
  ## asked for, as one step (undone at once with Ctrl+Z).
  var w = -1
  for j, x in state.editImports:
    if x.job == m.job: w = j
  if w < 0: return
  let (_, path, by, replace, label) = state.editImports[w]
  state.editImports.delete w
  let disk = diskOf(path)
  let name = m.importedList.extractFilename
  let target = disk.extractFilename
  if m.importFailure.len > 0:
    state.log.add(sevError, "edits", "Cannot import the edits in " & m.importedList & ": " &
      m.importFailure & ". Nothing was changed.")
    return
  var problems = move m.importProblems
  let id = m.importIdentity
  let hasId = m.importHasIdentity
  var l = move m.importedEdits
  state.logProblems("edits", problems)
  let i = block:
    var at = -1
    for j, s in state.sessions:
      if not s.derived and s.diskPath == disk: at = j
    at
  if i < 0:
    state.log.add(sevWarning, "edits", target & " was closed before its edits in " & name &
      " were read: nothing was changed.")
    return
  let s = state.sessions[i]
  var outside = m.importOutside # left out by the job: past the last trace
  for edit in TraceEdit: # a file of that name opened again since, shorter
    let before = l.lists[edit].len
    l.lists[edit].keepItIf(it < s.len)
    outside += before - l.lists[edit].len
  if outside > 0:
    state.log.add(sevWarning, "edits", plural(outside, "trace") & " of " & name &
      " are past the last trace of " & target & " (" & $s.len & "): left out.")
  let words = state.checkingWords(disk)
  if words.len > 0:
    state.log.add(sevWarning, "edits", "The edits in " & name & " were not applied: " & words &
      ". Import them again once that is done.")
    return
  let at = state.rememberedAt(path)
  if hasId and at >= 0 and state.remembered[at].state notin {rsReading, rsSession} and
      not sameData(id, state.remembered[at].identity):
    state.log.add(sevWarning, "edits", name & " was made on another file than " & target &
      " (its size or its bytes differ): its edits are applied by trace number all the same; " &
      "Edit > Undo (Ctrl+Z) takes them away.")
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let given = l.minus(e.shown).count
  let takenOff = e.shown.minus(l).count
  let what = if replace and label.len > 0: label else: name
  let n = if replace: e.setTo(l, what, keeps(by)) else: e.takeIn(l, what, keeps(by))
  if n == 0:
    state.log.add(sevInfo, "edits", (if replace and label.len > 0: "The edits of " & label &
      " were on " & target & " already." else: "Every edit in " & name & " was on " & target &
      " already."))
  else:
    state.log.add(sevInfo, target, (if replace and label.len > 0: target & "'s edits became " &
      label & ": " & plural(given, "edit") & " given, " & plural(takenOff, "edit") &
      " taken off. Edit > Undo takes it back." else: e.undoText.capitalizeAscii & "."))
    state.editsChanged(path, e.nextUndo)

proc listMemory(state: var AppState) =
  ## `ckFileMemory`: lists what is remembered, on a job (`memoryList`).
  if not state.recordsOn:
    state.memoryList = MemoryList(listed: true, revision: state.memoryList.revision + 1,
      problems: @[if state.records.isNone: "nothing is remembered in this run (it keeps no " &
        "settings)" else: "what is remembered cannot be read (" & state.recordsWhy & ")"])
    return
  if state.memoryJob != NoJob: return
  state.memoryList.listing = true
  inc state.memoryList.revision
  state.memoryJob = state.jobs.submit(JobSpec(title: "List what is remembered about files",
    lane: jlInteractive), listMemoryWork(state.recordsAccess, state.inbox.poster))
  state.memoryExpect = state.memoryJob

proc lookAt(state: var AppState; folders: sink seq[LookFolder]) =
  ## Looks at the files of `folders` on a job (`lookWork`).
  if folders.len > 0:
    state.memoryLooks.add state.jobs.submit(JobSpec(title: "Look for the files File memory " &
      "lists", lane: jlInteractive), lookWork(folders, state.inbox.poster))
    state.lookGiven = folders

proc takeLooked(state: var AppState; m: sink Msg) =
  ## Where the files remembered in one folder stand.
  if m.job notin state.memoryLooks: return # a listing before
  var at = initTable[string, int]()
  for i, r in state.memoryList.records: at[r.doc] = i
  for x in m.looked:
    if x.doc in at:
      template r: untyped = state.memoryList.records[at[x.doc]]
      (r.gone, r.unreached, r.looking, r.silent) = (x.gone, x.unreached, false, false)
  inc state.memoryList.revision

proc followMemoryLook(state: var AppState) =
  ## Once a frame: a look whose folder's drive has not answered for
  ## `StallAfter` has that folder's files said "not answering" (never gone),
  ## and the folders after it looked at by a new job; the one held is left
  ## (cancelled), and what it posts if its drive answers is still taken.
  if state.memoryLooks.len == 0: return
  let job = state.memoryLooks[^1]
  let info = state.jobs.info(job)
  if info.isNone or info.get.state != jsRunning or
      info.get.notAnsweringFor < StallAfter: return
  let i = int(info.get.progress.done)
  if i notin 0 ..< state.lookGiven.len: return
  var docs = initHashSet[string]()
  for f in state.lookGiven[i].files: docs.incl f.doc
  for r in state.memoryList.records.mitems:
    if r.doc in docs and r.looking: (r.looking, r.silent) = (false, true)
  inc state.memoryList.revision
  discard state.jobs.cancel(job)
  let rest = state.lookGiven[i + 1 .. ^1]
  state.lookGiven.setLen 0
  state.lookAt(rest)

proc takeMemoryList(state: var AppState; m: sink Msg) =
  ## What the listing read. A list asked before the database was replaced is not applied:
  ## its content ids are row ids of the database that was.
  if m.job != state.memoryExpect or state.memoryExpect == NoJob: return
  state.memoryExpect = NoJob
  var records = move m.records
  # Whether each file is where it was seen: on a job, folder by folder, so
  # that a drive that does not answer holds none of the listing
  # (`followMemoryLook`).
  var at = initTable[string, int]()
  var folders: seq[LookFolder]
  for r in records:
    if r.looking:
      let dir = r.path.parentDir
      if dir notin at:
        at[dir] = folders.len
        folders.add (dir, @[])
      folders[at[dir]].files.add (r.doc, r.path, r.identity.size)
  folders.sort(proc (a, b: LookFolder): int = cmp(a.folder, b.folder))
  for r in records: state.memoryRetired.excl r.doc
  state.memoryList = MemoryList(records: records, problems: move m.listProblems,
    listed: true, revision: state.memoryList.revision + 1)
  state.memoryLooks.setLen 0
  state.lookAt(folders)

func memoryList*(state: AppState): lent MemoryList {.inline.} =
  ## What the File memory window lists (`ckFileMemory` reads it again).
  state.memoryList

proc forgetFiles(state: var AppState; cmd: Command) =
  ## `ckForgetFiles`: the contents and the edit sets set apart named by their keys
  ## (`recordKey`, `apartKey`: File memory's and the offers' `doc`) are removed from the records
  ## database, each said in the log; a file open now that was one of them is shown as it is on
  ## disk, its content made again at its next kept edit.
  if not keeps(cmd.origin):
    state.ignore(cmd, "what is remembered about files is the user's: an agent cannot remove it")
    return
  if not state.recordsOn:
    state.ignore(cmd, "nothing is remembered in this run")
    return
  var ops: seq[WriteOp] = @[]
  for key in cmd.forget:
    var kind: RecordKeyKind
    var n = 0'i64
    if not parseRecordKey(key, kind, n):
      state.ignore(cmd, "\"" & key & "\" is not a key of what is remembered")
    elif key in state.memoryRetired:
      state.ignore(cmd, "\"" & key & "\" is from the database that was replaced")
    else:
      var rec = FileRecord()
      for r in state.memoryList.records:
        if r.doc == key and rec.doc.len == 0: rec = r
      for path, list in state.earlier.mpairs:
        for x in list:
          if x.doc == key and rec.doc.len == 0: rec = x
        list.keepItIf(it.doc != key)
      if kind == kcApart: ops.add removeApartOp(n)
      else:
        let c = ContentId(n)
        ops.add removeOp(@[c])
        for i in 0 ..< state.remembered.len:
          template r: untyped = state.remembered[i]
          if r.content == c:
            (r.content, r.state) = (NoContent, rsNew)
            if state.keyOf(r.path) in state.edits:
              state.edits[state.keyOf(r.path)].forget()
              state.editsChanged(r.path)
          if r.candidates.anyIt(it.id == c): # being checked against it: never its own now
            r.candidates.keepItIf(it.id != c)
            if r.state == rsChecking and r.candidates.len == 0: state.becomeNew(i)
        state.bound.del n
        state.parked.del n
      let name = if rec.name.len > 0: rec.name else: key
      state.log.add(sevInfo, "file memory", "Forgot " & name & " (" & keptWords(rec.edits) &
        (if rec.path.len > 0: ", last seen at " & rec.path else: "") & ").")
      state.memoryList.records.keepItIf(it.doc != key)
      inc state.memoryList.revision
  if ops.len > 0: discard state.sendRecords(ops, rwOther)

proc takeEditsWritten(state: var AppState; w: RecWrite; ans: Answer; failed: string)
proc takeMade(state: var AppState; w: RecWrite; ans: Answer; failed: string)

proc sayWriteFailed(state: var AppState; path, failed: string) =
  ## A write of what is remembered failed: said once until a write is made (`writeSaid`).
  if not state.writeSaid:
    state.writeSaid = true
    let name = if path.len > 0: path.extractFilename else: "file memory"
    state.log.add(sevWarning, name, "What is remembered " & (if path.len > 0: "about " &
      name & " " else: "") & "cannot be written (" & failed & "): it is kept for this " &
      "session; the next change tries again.")

proc takeTheirs(state: var AppState; c: int64; theirs: EditLists) =
  ## Another program (a second viewSEG) wrote content `c`'s edits: what both kept is kept
  ## (`merged`, from what this run last knew the row to hold), shown on the files bound to it
  ## (or kept with its parked edits), written back when it differs from theirs, and said.
  template b: untyped = state.bound[c]
  let at = state.boundPath(ContentId(c))
  if at < 0:
    if c in state.parked:
      let now = merged(b.base, state.parked[c].kept, theirs)
      if now != state.parked[c].kept: state.parked[c].adopt(now)
      b.savedRev = if now == theirs: state.parked[c].keptRevision else: -1
    b.base = theirs
    return
  let path = state.remembered[at].path
  let name = path.extractFilename
  template e: untyped = state.edits.mgetOrPut(state.keyOf(path), FileEdits())
  let now = merged(b.base, e.kept, theirs)
  b.base = theirs
  if now != e.kept: e.adopt(now)
  b.savedRev = if now == theirs: e.keptRevision else: -1
  state.log.add(sevInfo, name, "Another viewSEG changed the edits remembered for " & name &
    " meanwhile; both are kept: " & keptWords(e.kept) & " now.")
  state.editsChanged(path)

proc readRow(row: EditsRow; problems: var seq[string]): EditLists =
  var outside = 0
  row.toEditLists(problems, high(int), outside)

proc takeEditsWritten(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  ## What an edits write came to (`writeEdits`): the revision it made, and what the row holds
  ## now (the base of the next merge); another program's write first (`ewConflict`: merged,
  ## `takeTheirs`; a row this version cannot read is left as it is); the content gone
  ## (`ewGone`: another program forgot it: made again once, by its stamp, with these edits,
  ## and said).
  let c = int64(w.content)
  if c notin state.bound or state.bound[c].writing != ans.request: return
  template b: untyped = state.bound[c]
  b.writing = NoRequest
  if failed.len > 0:
    b.savedRev = b.sentRev # (tried again at the next change, not every frame)
    if not b.failSaid:
      b.failSaid = true
      state.sayWriteFailed(w.path, failed)
    return
  let res = ans.results[0].edits
  case res.outcome
  of ewWritten:
    (b.revision, b.base, b.savedRev, b.failSaid) = (res.revision, b.sent, b.sentRev, false)
    state.writeSaid = false
  of ewConflict:
    b.revision = if res.stored.isSome: res.stored.get.revision else: 0
    var theirs = EditLists()
    if res.stored.isSome:
      var problems: seq[string] = @[]
      theirs = readRow(res.stored.get, problems)
      b.extra = res.stored.get.extra
      if problems.len > 0:
        b.unreadable = true
        let name = if w.path.len > 0: w.path.extractFilename else: "a file"
        state.log.add(sevWarning, name, "Another viewSEG wrote what is remembered about " &
          name & " in a form this version cannot read (" & problems[0] & "): it is left " &
          "as it is, and the edits shown are kept for this session only.")
        return
    state.takeTheirs(c, theirs)
  of ewGone:
    let at = state.boundPath(w.content)
    if b.remade or at < 0:
      b.savedRev = b.sentRev
      state.sayWriteFailed(w.path, "its record was removed")
    else:
      b.remade = true
      template r: untyped = state.remembered[at]
      let name = r.path.extractFilename
      if not b.goneSaid:
        b.goneSaid = true
        state.log.add(sevInfo, name, name & "'s record was removed by another viewSEG; it " &
          "is remembered again with the edits shown here.")
      let full = if r.identity.fullKnown: some(r.identity.full) else: none(uint64)
      let e = state.editsAt(r.path)
      let id = state.records.send(writeRequest(state.storeFor(r.path), @[makeOp(
        r.identity.size, r.identity.quick, full, 0, nsOf(getTime()), r.path, name,
        nsOf(r.modified), e.kept, b.extra)]))
      if id != NoRequest:
        b.writing = id # (no other write of it meanwhile)
        state.recRequests[uint64(id)] = RecWrite(kind: rwRemake, content: w.content,
          path: r.path, sent: e.kept, sentRev: e.keptRevision)

proc takeMade(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  ## A content made for a file with its first edits (`makeContent`), or made again after
  ## another program removed it: the files waiting for it are bound to it, its hash of every
  ## byte given or taken, the choice of what it is treated as handed over; a content that had
  ## edits already (another program's) is merged as a conflict is.
  if failed.len > 0 or ans.results.len == 0:
    for i in 0 ..< state.remembered.len:
      if state.remembered[i].making == ans.request:
        state.remembered[i].making = NoRequest
        state.remembered[i].state = rsSession
    if w.kind == rwRemake and int64(w.content) in state.bound:
      state.bound[int64(w.content)].writing = NoRequest
    state.sayWriteFailed(w.path, if failed.len > 0: failed else: "no answer")
    return
  let res = ans.results[0]
  let id = res.id
  var b = Bound(savedRev: -1)
  if w.kind == rwRemake:
    if not state.bound.pop(int64(w.content), b): return
    for x in state.remembered.mitems:
      if x.content == w.content: x.content = id
    var e: FileEdits
    if state.parked.pop(int64(w.content), e): state.parked[int64(id)] = move e
  else:
    var made: seq[int] = @[]
    for i in 0 ..< state.remembered.len:
      template r: untyped = state.remembered[i]
      if r.making == ans.request:
        r.making = NoRequest
        if r.state == rsNew and r.content == NoContent:
          (r.state, r.content) = (rsConfirmed, id)
          made.add i
    if made.len == 0: return
    if int64(id) in state.bound: b = state.bound[int64(id)]
    var seen: seq[WriteOp] = @[]
    for i in made:
      template r: untyped = state.remembered[i]
      if r.path != w.path: # (a path that shares its edits: seen too, so its stamp confirms it)
        seen.add sightingOp(id, r.path, r.path.extractFilename, nsOf(r.modified),
          nsOf(getTime()))
      if r.identity.fullKnown:
        discard state.sendRecords(@[fullOp(id, r.identity.full)], rwOther, id, r.path)
      else: state.hashFile(i)
      if state.treatParts.getOrDefault(r.path) != {}: state.storeTreat(id, r.path)
    if seen.len > 0: discard state.sendRecords(seen, rwOther, id)
  b.writing = NoRequest
  if w.sentRev == -2: # (made for a choice alone: no edits written with it)
    state.bound[int64(id)] = b
  else:
    case res.edits.outcome
    of ewWritten:
      (b.revision, b.base, b.savedRev) = (res.edits.revision, w.sent, w.sentRev)
      state.bound[int64(id)] = b
    of ewConflict:
      b.revision = if res.edits.stored.isSome: res.edits.stored.get.revision else: 0
      state.bound[int64(id)] = b
      var theirs = EditLists()
      if res.edits.stored.isSome:
        var problems: seq[string] = @[]
        theirs = readRow(res.edits.stored.get, problems)
        state.bound[int64(id)].extra = res.edits.stored.get.extra
      state.takeTheirs(int64(id), theirs)
    of ewGone:
      state.bound[int64(id)] = b
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == id: state.linkSame(i)

proc joinInto(state: var AppState; dup, keep: ContentId; path: string) =
  ## Content `dup` turned out to have the hash of every byte of `keep` (two rows of one
  ## content: made before either hash was known): the store thread joins them in one write
  ## (`joinContents`), and the files of `dup` are bound to `keep` once it has (`takeJoined`).
  ## No write of `dup`'s edits is handed over meanwhile.
  if int64(dup) in state.bound:
    if state.bound[int64(dup)].joining: return
    state.bound[int64(dup)].joining = true
  let id = state.records.send(writeRequest(state.storeFor(path), @[joinOp(dup, keep,
    nsOf(getTime()))]))
  if id != NoRequest:
    state.recRequests[uint64(id)] = RecWrite(kind: rwJoin, content: dup, other: keep,
      path: path)

proc takeJoined(state: var AppState; w: RecWrite; ans: Answer; failed: string) =
  ## Two contents of one hash joined (`joinInto`): the files bound to the one that went are
  ## bound to the one kept, with the joined edits (said in one line when they differed); the
  ## files already bound to that one share their edits now (`link`).
  let dup = int64(w.content)
  let keep = int64(w.other)
  if ans.results.len == 0 or failed.len > 0 or not ans.results[0].join.done:
    if dup in state.bound: state.bound[dup].joining = false
    return
  let j = ans.results[0].join
  var joined = EditLists()
  var problems: seq[string] = @[]
  if j.edits.isSome: joined = readRow(j.edits.get, problems)
  var b = Bound(savedRev: -1)
  discard state.bound.pop(dup, b)
  b.joining = false
  var e: FileEdits
  if state.parked.pop(dup, e): state.parked[keep] = move e
  var said = false
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == ContentId(dup):
      state.remembered[i].content = ContentId(keep)
      template fe: untyped = state.edits.mgetOrPut(state.keyOf(state.remembered[i].path),
        FileEdits())
      let now = merged(b.base, fe.kept, joined)
      if now != fe.kept:
        fe.adopt(now)
        state.editsChanged(state.remembered[i].path)
      if j.differed and not said:
        said = true
        let name = state.remembered[i].path.extractFilename
        state.log.add(sevInfo, name, name & " holds the content remembered under another " &
          "name too: their edits are joined, " & keptWords(now) & " now.")
  for i in 0 ..< state.remembered.len: # (a file being checked against the row that went)
    template r: untyped = state.remembered[i]
    if r.candidates.anyIt(it.id == ContentId(dup)):
      r.candidates.keepItIf(it.id != ContentId(dup))
      if r.state == rsChecking and r.candidates.len == 0: state.becomeNew(i)
  if keep notin state.bound:
    state.bound[keep] = Bound(savedRev: -1)
  template k: untyped = state.bound[keep]
  if j.edits.isSome:
    (k.revision, k.base, k.extra) = (j.edits.get.revision, joined, j.edits.get.extra)
  k.savedRev = -1 # (written if what is shown differs from what was joined)
  for i in 0 ..< state.remembered.len:
    if state.remembered[i].content == ContentId(keep): state.linkSame(i)

proc takeRecords(state: var AppState; m: sink Msg) =
  ## What the store thread says: where the records database stands, what a write or a read
  ## came to, and what another program changed.
  case m.kind
  of mkRecordsState:
    let st = m.recStatus
    if st.state == ssClosed: state.reopenIfImportClosed(st.store)
    if st.store == state.recordsStore and st.store != NoStore:
      (state.recordsState, state.recordsWhy) = (st.state, st.why)
      if st.state == ssUnavailable:
        if not state.recordsSaid:
          state.recordsSaid = true
          state.log.add(sevWarning, "file memory", "What is remembered about files cannot be " &
            "kept in this run: " & st.path & " cannot be opened (" & st.why & "). Edits are " &
            "kept for this session only.")
        for r in state.remembered.mitems: r.state = rsSession
  of mkRecordsLookedUp:
    let ans = m.recAnswer
    for i in 0 ..< state.remembered.len:
      if state.remembered[i].lookup == ans.request and ans.request != NoRequest:
        state.remembered[i].lookup = NoRequest
        if ans.kind == akOk and ans.lookups.len == 1: state.takeLookup(i, ans.lookups[0])
        else: state.lostRecords(i, ans.why)
        return
  of mkRecordsWritten, mkRecordsPage, mkRecordsDone:
    var w: RecWrite
    if not state.recRequests.pop(uint64(m.recAnswer.request), w): return
    var failed = ""
    if m.recAnswer.kind != akOk: failed = m.recAnswer.why
    for r in m.recAnswer.results:
      if failed.len == 0 and r.failed.len > 0: failed = r.failed
    case w.kind
    of rwEdits: state.takeEditsWritten(w, m.recAnswer, failed)
    of rwMake, rwRemake: state.takeMade(w, m.recAnswer, failed)
    of rwTreat, rwOther:
      if failed.len > 0: state.sayWriteFailed(w.path, failed)
      else:
        for r in m.recAnswer.results:
          if r.full.outcome == sfDuplicate and r.full.other.isSome and
              w.content != NoContent and r.full.other.get != w.content:
            state.joinInto(w.content, r.full.other.get, w.path)
    of rwJoin: state.takeJoined(w, m.recAnswer, failed)
    of rwChanged:
      for row in m.recAnswer.rows:
        let c = int64(row.id)
        if c in state.bound and state.bound[c].writing == NoRequest and row.edits.isSome and
            row.edits.get.revision != state.bound[c].revision:
          state.bound[c].revision = row.edits.get.revision
          var problems: seq[string] = @[]
          var outside = 0
          state.takeTheirs(c, row.edits.get.toEditLists(problems, high(int), outside))
  of mkRecordsChanged:
    let ch = m.recChange
    if ch.store == state.recordsStore and state.recordsOn:
      var ids: seq[ContentId] = @[]
      for c in state.bound.keys:
        if ch.overflow or ContentId(c) in ch.ids: ids.add ContentId(c)
      if ids.len > 0:
        let id = state.records.send(contentsRequest(state.recordsStore, ids))
        if id != NoRequest: state.recRequests[uint64(id)] = RecWrite(kind: rwChanged)
  else: discard

proc readTraceHeaders*(state: var AppState; i, index: int): JobId =
  ## Reads trace `index` of open file `sessions[i]` on a job: its keys and
  ## the fields of its headers, from the file's map, which may be on a drive
  ## that does not answer (never on this thread). `takeTraceRead` gives what
  ## it read once its job has posted it.
  let s = state.sessions[i]
  state.jobs.submit(JobSpec(title: "Read the headers of trace " & $(index + 1) & " of " & s.name,
    lane: jlInteractive, reads: @[s.path]), traceHeadersWork(s.filePtr, s.path, s.size, index,
    state.inbox.poster))

proc takeTraceRead*(state: var AppState; job: JobId; keys: var TraceKeys;
    rows: var seq[HeaderRow]; vendor: var VendorShown): bool =
  ## What job `job` of `readTraceHeaders` read, once it has posted it (then
  ## it is given once); false until then, and for any other job.
  for i in 0 ..< state.traceReads.len:
    if state.traceReads[i].job == job:
      keys = state.traceReads[i].keys
      rows = move state.traceReads[i].rows
      vendor = move state.traceReads[i].vendor
      state.traceReads.delete(i)
      return true
  false

proc readPositions(state: var AppState; s: Session) =
  ## Reads the source and receiver positions of open file `s` on a job: its
  ## layer of the survey. A derived view has no layer of its own: the file
  ## on disk was read when it was opened.
  if s.derived: return
  let job = state.jobs.submit(JobSpec(title: "Read the positions in " & s.name,
    lane: jlInteractive, reads: @[s.path]), positionsWork(s.filePtr, s.path,
    fileKind(s.file.kind), s.id, s.base, state.inbox.poster))
  state.loading.add Loading(job: job, path: s.path, session: s.id)

func derivedRuns*(state: AppState): int {.inline.} =
  ## How many times the O records were derived from the X records for the records'
  ## check (once for each relation file, not once for each file checked).
  state.derived.runs

func relationLayer*(state: AppState): int =
  ## The first loaded survey file with relations (X records): what the
  ## records of the open files are checked against; -1 for none.
  for i in 0 ..< state.survey.layers.len: # indexed: a loop over the layers copies them
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile and l.xRuns > 0: return i
  -1

func checkLayer(state: AppState): int =
  ## The loaded survey file the records of open files are checked against: the first with
  ## X records (`relationLayer`), else the first with O records alone (its receiver
  ## gathers are checked; its shots have no X records); -1 for none.
  result = state.relationLayer
  if result < 0: result = state.survey.listedLayer(rdReceiver)

func checkKey(state: AppState): (SurveyLayerId, SurveyLayerId) =
  ## What the records are checked against: the ids of the layer of `checkLayer` and of
  ## the layer whose O records serve the receiver gathers; compared before and after a
  ## change of the survey, to know whether to check again.
  let c = state.checkLayer
  let o = state.survey.listedLayer(rdReceiver)
  let cid = if c >= 0: state.survey.layers[c].id else: NoSurveyLayer
  let oid = if o >= 0: state.survey.layers[o].id else: NoSurveyLayer
  (cid, oid)

func joinedRelations(state: AppState; session: SessionId): int =
  ## The index in `joins` of open file `session`'s join when its survey has
  ## relation records (what its records are then checked against); -1 when not.
  let j = state.joinedOf(session)
  if j >= 0 and state.joins[j].survey.relations > 0: j else: -1

func fileNames(files: openArray[JoinFile]): string =
  var names: seq[string]
  for f in files: names.add f.path.extractFilename
  names.join(", ")

func derivedCount*(state: AppState): int {.inline.} =
  ## How many derivations of O records are held, or being made: the survey's X file's,
  ## and each joined file's own geometry's.
  state.derived.entries.len

proc resetDerived(state: var AppState) =
  ## The derived O records dropped and their jobs cancelled (the survey went); the count
  ## of runs stays.
  for e in state.derived.entries:
    if e.job != NoJob: discard state.jobs.cancel(e.job)
  state.derived.entries.setLen 0

func surveyXSource*(state: AppState): ref SurveyGeometry =
  ## What the survey's O records are derived from when no loaded file has O records: the
  ## X records of its relation file (`relationLayer`). Nil when a loaded file has O
  ## records (they serve, never derived ones), or none has X records.
  let r = state.relationLayer
  if r >= 0 and state.survey.listedLayer(rdReceiver) < 0: state.survey.layers[r].relations
  else: nil

func isSurveyFile(state: AppState; g: ref SurveyGeometry): bool =
  ## Whether `g` is the relations of a loaded survey file (a join may read one's).
  for i in 0 ..< state.survey.layers.len:
    if state.survey.layers[i].origin == loSurveyFile and state.survey.layers[i].relations == g:
      return true

func isJoinOwn(state: AppState; g: ref SurveyGeometry): bool =
  ## Whether `g` is a join's own geometry or relations, not a loaded survey file's.
  if state.isSurveyFile(g): return false
  for j in 0 ..< state.joins.len:
    if state.joins[j].relations == g or state.joins[j].geometry == g: return true

func wanted(state: AppState; e: DerivedEntry): bool =
  ## Whether derivation `e` still serves: the survey's X file's as it is loaded now, or a
  ## join's own geometry's.
  e.source == state.surveyXSource or state.isJoinOwn(e.source)

proc pruneDerived(state: var AppState) =
  ## Drops the derivations no longer wanted, cancelling their jobs: the survey's when its
  ## X file was unloaded (or another is now first) or an O file loaded, a join's when its
  ## geometry is gone. Nothing of a removed layer stays held.
  template d: untyped = state.derived
  var k = 0
  while k < d.entries.len:
    if not state.wanted(d.entries[k]):
      if d.entries[k].job != NoJob: discard state.jobs.cancel(d.entries[k].job)
      d.entries.delete k
    else: inc k

proc derivedFor(state: var AppState; source: ref SurveyGeometry; ready: var bool;
    retry = false): ref SurveyGeometry =
  ## The O records derived from the X records of `source` (the survey's X file,
  ## `surveyXSource`, or a join's own geometry), made on a job once for it
  ## (`state.derived`, found by the identity of `source`; one no longer wanted is
  ## dropped); nil for no `source`. `ready` false while the job runs: the check waits
  ## for it (`takeDerived`). A job that ended without them (cancelled, failed) is not
  ## started again but with `retry` (the user asking: a file opened, Retry); `ready` is
  ## false then too, and the cells keep the note why.
  ready = true
  if source.isNil: return nil
  template d: untyped = state.derived
  state.pruneDerived()
  var at = -1
  for i in 0 ..< d.entries.len:
    if d.entries[i].source == source: at = i
  if at < 0:
    d.entries.add DerivedEntry(source: source)
    at = d.entries.high
  if not d.entries[at].relations.isNil: return d.entries[at].relations
  ready = false
  if retry: d.entries[at].failed = ""
  if d.entries[at].job != NoJob or d.entries[at].failed.len > 0: return nil
  inc d.runs
  d.entries[at].job = state.jobs.submit(JobSpec(title: "Derive the receivers' shots from " &
    "the X records", lane: jlBackground, auto: true), deriveReceiversWork(addr source[],
    state.inbox.poster))
  state.checking.add (d.entries[at].job, source)

proc surveyReceivers(state: var AppState; ready: var bool; retry = false): ref SurveyGeometry =
  ## The O records the survey's receiver gathers are checked against: the first loaded
  ## file's with O records, else those derived from its X file (`derivedFor`; `ready`
  ## false while they are made); nil for none.
  ready = true
  let o = state.survey.listedLayer(rdReceiver)
  if o >= 0: state.survey.layers[o].relations
  else: state.derivedFor(state.surveyXSource, ready, retry)

func derivedFailed(state: AppState): string =
  ## Why the survey's derivation of the O records ended without them; "" when it did not.
  let x = state.surveyXSource
  if not x.isNil:
    for e in state.derived.entries:
      if e.source == x: return e.failed

func derivedReceivers*(state: AppState): ref SurveyGeometry =
  ## The O records derived from the survey's X file (`relationLayer`), when no loaded file
  ## has O records and they are made: the one derivation the Records window, the record
  ## shown and the map's template box read for a receiver gather. Nil for none, and while
  ## they are being made.
  let x = state.surveyXSource
  if not x.isNil:
    for e in state.derived.entries:
      if e.source == x: return e.relations

func madeRelations*(state: AppState; domain: RelationDomain): ref SurveyGeometry =
  ## The relation records of `domain` made, not read, that the map reads where no loaded
  ## file has records of `domain`: for a receiver gather the O records derived from the X
  ## file (`derivedReceivers`), else those made from the template (`spreads`); nil for none.
  result = if domain == rdReceiver: state.derivedReceivers else: nil
  if result.isNil: result = state.spreads.relations

proc checkRecords(state: var AppState; s: Session; retry = false) =
  ## Checks the records of open file `s` on a job (the Records window's
  ## planned and missing stations): against the survey it was joined with
  ## when that has relation records, else against the loaded relation file;
  ## or clears the check when there is neither. `retry`: the user asks, and O records
  ## whose derivation ended without them are derived again (`derivedFor`).
  if s.noSeismic:
    s.setChecks("", [], []) # nothing of it is on a survey's stations
    return
  var gathers = newSeq[Slice[int]](s.gathers.len)
  var kinds = newSeq[GatherKind](s.gathers.len)
  for i, g in s.gathers: (gathers[i], kinds[i]) = (g.traces, g.kind)
  let j = state.joinedRelations(s.id)
  let opts = state.settings.join
  var wantsReceivers = false
  for r in s.records:
    if r.side == sdReceiver: wantsReceivers = true
  if j >= 0:
    template x: untyped = state.joins[j]
    let g = if x.relations.isNil: x.geometry else: x.relations
    var ready = true
    var orel: ref SurveyGeometry = nil
    if wantsReceivers and g[].relationCount(rdReceiver) == 0:
      # a loaded survey file's X records are the survey's: its O records, or the ones derived
      # from its X file; a join's own geometry is derived from itself alone
      orel = if state.isSurveyFile(g): state.surveyReceivers(ready, retry)
             else: state.derivedFor(g, ready, retry)
    if not ready: return
    let job = state.jobs.submit(JobSpec(title: "Check the records of " & s.name &
      " against the survey imported", lane: jlBackground, auto: true, reads: @[s.path]), checkWork(
      s.filePtr,
      s.id, gathers, addr g[], fileNames(x.files), NoSurveyLayer, state.inbox.poster,
      x.options.traceMatch, kinds, (if orel.isNil: nil else: addr orel[])))
    state.checking.add (job, g)
    if not orel.isNil: state.checking.add (job, orel)
    return
  let r = state.checkLayer
  if r < 0:
    s.setChecks("", [], [])
    return
  template l: untyped = state.survey.layers[r]
  # The O records of a loaded file of their own serve the receiver gathers, else the ones
  # derived from the X file (the one derivation the record shown and the box read too).
  var ready = true
  var orel: ref SurveyGeometry = nil
  if l.relations[].relationCount(rdReceiver) == 0 and
      (wantsReceivers or state.survey.listedLayer(rdReceiver) >= 0):
    orel = state.surveyReceivers(ready, retry)
  if not ready: return
  # The job reads the layer's relations where they are (a copy of a large X
  # file's took a frame per file opened); they are kept until it ends, also
  # when the layer is unloaded meanwhile.
  let job = state.jobs.submit(JobSpec(title: "Check the records of " & s.name & " against " &
    l.name, lane: jlBackground, auto: true, reads: @[s.path]), checkWork(s.filePtr, s.id, gathers,
    addr l.relations[], l.name, l.id, state.inbox.poster, opts.traceMatch, kinds,
    (if orel.isNil: nil else: addr orel[])))
  state.checking.add (job, l.relations)
  if not orel.isNil: state.checking.add (job, orel)

proc retryDerived(state: var AppState) =
  ## The user asks again (Retry): O records whose derivation ended without them are
  ## derived again, and the records waiting for them checked.
  var failed = false
  for e in state.derived.entries:
    if e.failed.len > 0: failed = true
  if failed:
    for s in state.sessions: state.checkRecords(s, retry = true)

proc takeDerived(state: var AppState; m: sink Msg) =
  ## The O records derived for the check: kept for their source, and every open file's
  ## records checked again with them; the survey's are the map's planned spreads too.
  if m.derived.isNil: return
  var at = -1
  for i in 0 ..< state.derived.entries.len:
    if state.derived.entries[i].job == m.job: at = i
  if at < 0: return
  state.derived.entries[at].relations = move m.derived
  if state.derived.entries[at].source == state.surveyXSource: inc state.spreads.revision
  for s in state.sessions: state.checkRecords(s)

proc takeChecked(state: var AppState; m: sink Msg) =
  ## An open file's records checked against the survey it was joined with,
  ## or against a relation file that is still the one loaded, with the
  ## file's keys as they were.
  let i = state.findSession(m.checkedSession)
  if i < 0 or state.sessions[i].keysRevision != m.keysRevision: return
  let joined = state.joinedRelations(m.checkedSession) >= 0
  let r = state.checkLayer
  if (m.againstLayer == NoSurveyLayer and joined) or (not joined and r >= 0 and
      state.survey.layers[r].id == m.againstLayer):
    state.sessions[i].setChecks(m.against, m.planned, m.plannedMissing, m.unlisted,
      m.duplicates)

func readAs(l: SurveyLayer; lines: JoinOptions): bool =
  ## Whether survey file layer `l` was read with `lines`' line names and
  ## trailing digits.
  l.sameLineNames(lines.lineNaming, lines.trailingDigits)

func contentsListed(state: AppState; path: string): set[SurveyContent] =
  ## The kinds of record the file list says survey file `path` holds; none when it is
  ## not listed or says several kinds.
  let e = state.files.find(path)
  if e < 0: return {}
  contentsOf(state.files.entries[e].kind, relationDomainOf(path))

func importRefusal(state: AppState; path: string): string =
  ## Why survey file `path` is not loaded now: an import is under way that reads a file of
  ## its kind (or the file's kind is not known before it is read); "" when it may be.
  if not state.importing or state.joining.auto: return "" # (the project's own match is none)
  let name = path.extractFilename
  let kinds = state.contentsListed(path)
  var first = ""
  for f in state.joining.files:
    if f.kind == jkCsv: continue
    let theirs = state.contentsListed(f.path)
    if first.len == 0: first = f.path.extractFilename
    if f.path == path or kinds == {} or theirs == {} or kinds * theirs != {}:
      return f.path.extractFilename & " is being imported: wait for the import or cancel it, " &
        "then load " & name & "."
  if kinds == {}:
    return "A survey import is under way: wait for it or cancel it, then load " & name & "."

proc placeOf(state: AppState; path: string): FilePlace =
  ## What a job needs to place survey file `path`: the map's system as the target, and the
  ## system the user chose for the file this run (`ckChooseCrs`) as its source. With no
  ## choice the job takes what the file's headers state, and else the target's
  ## (`readSurveyFile`). A file the project keeps is placed with `placeOfSurvey`.
  result = FilePlace(name: path.extractFilename, target: state.mapCrs)
  var chosen = CrsDef()
  if state.crsChoices.chosenFor(path, chosen):
    result.source = some(SourceCrs(def: chosen, origin: coUser))

proc copyAt(state: AppState; path: string): int =
  ## The survey copy whose copy or original is `path`; -1 when the project keeps none.
  result = -1
  if path.len == 0 or not state.inProject: return
  template p: untyped = state.project
  for i, c in p.doc.survey:
    if p.dir.partOf(c.copy) == path or c.original.absolute == path: return i

proc surveyLoaded(state: AppState; path: string): bool =
  ## Whether survey file `path` is loaded: it is a survey layer, or the project keeps a
  ## copy of it (that copy, or the original it was copied from).
  if path.len == 0: return false
  if state.survey.findFile(path) >= 0 or state.copyAt(path) >= 0: return true
  let asked = canonical(path)
  asked != path and (state.survey.findFile(asked) >= 0 or state.copyAt(asked) >= 0)

proc placeOfSurvey(state: AppState; path: string): FilePlace =
  ## `placeOf` for a file the project keeps: a choice for the copy or its original, else the
  ## system kept on the copy. With no copy, `placeOf`. The job reads what the headers say.
  result = state.placeOf(path)
  let i = state.copyAt(path)
  if i < 0: return
  template c: untyped = state.project.doc.survey[i]
  if result.source.isNone and c.original.absolute.len > 0 and c.original.absolute != path:
    let alt = state.placeOf(c.original.absolute)
    if alt.source.isSome: result.source = alt.source
  if result.source.isNone and c.crs.isSome: result.source = c.crs

proc userChose(state: AppState; path: string): Option[SourceCrs] =
  ## The system the user chose for `path` this session; none when they did not.
  var chosen = CrsDef()
  if path.len > 0 and state.crsChoices.chosenFor(path, chosen):
    result = some(SourceCrs(def: chosen, origin: coUser))

proc putUserCrs(c: var SurveyCopy; chosen: SourceCrs): bool =
  ## Stores `chosen` on `c` when it is not there already. The result says it changed.
  ## What the headers say is not stored.
  let next = some(chosen)
  if c.crs == next: return false
  c.crs = next
  c.crsLater = @[]
  result = true

func earlierCopy(before: seq[SurveyCopy]; c: SurveyCopy): int =
  ## The copy in `before` of the same original as `c`; -1 when this keep is the first.
  result = -1
  if c.original.absolute.len == 0: return
  for i, old in before:
    if old.original.absolute == c.original.absolute: return i

proc storableChose(state: AppState; path: string): Option[SourceCrs] =
  ## The session choice for `path`, when it was allowed to be kept when it was made.
  if path.len == 0 or not state.crsChoiceStores.getOrDefault(path): return
  result = state.userChose(path)

proc stampChosenCopies(state: var AppState; before: seq[SurveyCopy]) =
  ## A system chosen for a file just copied, and allowed to be stored when it was chosen,
  ## is kept on that new copy. A file the project already kept keeps the choice it had: a
  ## later keep does not write a session choice over it. What the headers say is not stored.
  if not state.inProject: return
  template p: untyped = state.project
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    let old = earlierCopy(before, c)
    if old >= 0:
      c.crs = before[old].crs
      c.crsLater = before[old].crsLater
    else:
      var chosen = state.storableChose(c.original.absolute)
      if chosen.isNone: chosen = state.storableChose(p.dir.partOf(c.copy))
      if chosen.isSome: discard putUserCrs(c, chosen.get)

proc keepChosenOnCopy(state: var AppState; path: string; def: CrsDef) =
  ## The choice just applied for `path` is kept on that file's survey copy, when the
  ## project holds one and can be written.
  if not state.inProject or state.project.readOnly or path.len == 0: return
  let next = SourceCrs(def: def, origin: coUser)
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if c.original.absolute == path or p.dir.partOf(c.copy) == path:
      if putUserCrs(c, next): changed = true
  if changed: state.projectChanged()

proc dropChosenOnCopy(state: var AppState; path: string) =
  ## The choice for `path` was taken back: that copy keeps none, so the next open reads
  ## what the file says.
  if not state.inProject or state.project.readOnly or path.len == 0: return
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if (c.original.absolute == path or p.dir.partOf(c.copy) == path) and
        c.crs.isSome and c.crs.get.origin == coUser:
      c.crs = none(SourceCrs)
      c.crsLater = @[]
      changed = true
  if changed: state.projectChanged()

func placedAs(l: SurveyLayer; place: FilePlace): bool =
  ## Whether `l` was placed into the target of `place`, from the system chosen in it; with no
  ## choice, from what its headers state or the target's (a relation file has no points to
  ## place).
  let target = if place.target.isSome: normalCode(place.target.get.code) else: ""
  let chosen = if place.source.isSome: normalCode(place.source.get.def.code) else: ""
  if l.kind == fkSpsRelation: return true
  result = l.placed.target.id == target
  if result:
    result =
      if chosen.len > 0: not l.placed.sourceFromHeader and l.placed.source.id == chosen
      else: l.placed.sourceFromHeader or l.placed.assumed or l.placed.source.id.len == 0

func layerUnit(l: SurveyLayer): SurveyUnit =
  ## The unit of a survey file's coordinates as they are on the map: the target's when they
  ## were placed into it, else the file's own (`gridUnit`).
  if not l.placed.noTarget and l.placed.placedUnit != suNotGiven: l.placed.placedUnit
  elif l.gridUnit.known: unitOf(l.gridUnit)
  else: suNotGiven

proc loadSurvey(state: var AppState; path: string; quiet = false;
    lines = state.settings.join) =
  ## Loads survey file `path` (canonical) on a job, its text line names made
  ## numbers as the import's options `lines` say, unless it is being loaded
  ## already, or is loaded as the file list says it is now with those
  ## options; `quiet` says nothing then. A file the project keeps is placed from
  ## the system kept on its copy, as a restore is.
  let name = path.extractFilename
  let i = state.survey.findFile(path)
  let e = state.files.find(path)
  let refusal = state.importRefusal(path)
  if state.surveyLoading(path):
    if not quiet: state.log.add(sevInfo, name, name & " is already being loaded.")
  elif refusal.len > 0:
    state.log.add(sevWarning, name, refusal)
  elif i >= 0 and e >= 0 and state.files.entries[e].size == state.survey.layers[i].size and
      state.files.entries[e].modified == state.survey.layers[i].modified and
      state.survey.layers[i].readAs(lines) and
      state.survey.layers[i].placedAs(state.placeOfSurvey(path)):
    if not quiet: state.log.add(sevInfo, name, name & " is loaded already, as it is now.")
  else:
    let job = state.jobs.submit(JobSpec(title: "Load " & name, lane: jlInteractive,
      reads: @[path]), surveyWork(path, state.inbox.poster, lines, state.placeOfSurvey(path)))
    inc state.loadSerial
    state.loading.add Loading(job: job, path: path, order: state.loadSerial)

proc loaded(state: var AppState; job: JobId; layer: SurveyLayerId)

func orphanText(name: string; held, orphans: set[SurveyContent]; how: string): string =
  ## What is said of a file of several kinds that a file of fewer took the place of (or
  ## kept out): the kinds no loaded file holds now.
  var what: seq[string] = @[]
  for k in orphans: what.add (if k in {scReceivers, scSources}: $k & " points" else: $k &
    " records")
  name & " held " & kindsText(held) & ": its " & what.join(" and ") & " " & how &
    ", and no " & kindsText(orphans, "or") & " file is loaded now."

proc takeSurvey(state: var AppState; layer: sink SurveyLayer; job: JobId) =
  ## A layer a job made: an open file's positions, kept while the file is
  ## open and its keys are as they were read; or a survey file, in place of
  ## its layer from before.
  inc state.loadSerial
  layer.order = state.loadSerial # (a layer no ask made: now)
  for k in 0 ..< state.joining.orders.len: # an import's read: when it was asked
    if job != NoJob and job == state.joining.job and state.joining.orders[k].path == layer.path:
      layer.order = state.joining.orders[k].order
  for i, x in state.loading:
    if x.job == job:
      layer.order = x.order
      state.loading.delete(i)
      break
  let (name, path) = (layer.name, layer.path)
  let origin = layer.origin
  let problems = layer.problems
  case layer.origin
  of loTraces:
    let i = state.findSession(layer.session)
    if i < 0 or state.sessions[i].keysRevision != layer.keysRevision: return
    let placed = layer.points[prSource].len + layer.points[prReceiver].len
    let stations = layer.stationCount(prSource) + layer.stationCount(prReceiver)
    let located = layer.auxLocated
    discard state.survey.add(layer)
    state.adoptMapFile(origin, path)
    if placed == 0:
      # Field records often carry stations only: said once a folder, and not
      # once survey files are loaded.
      let folder = (if located > 0: "only auxiliary coordinates: " else: "no coordinates: ") &
        path.parentDir
      var surveyFiles = false # by index: `anyIt` would copy every layer
      for i in 0 ..< state.survey.layers.len:
        if state.survey.layers[i].origin == loSurveyFile: surveyFiles = true
      if folder notin state.saidPositions and (located > 0 or not surveyFiles):
        state.saidPositions.incl folder
        if located > 0:
          # the headers do give coordinates, on traces that are not seismic
          state.log.add(sevInfo, name, "Only auxiliary traces of " & name & " carry " &
            "coordinates (" & plural(located, "trace") & "), and auxiliary traces " &
            "are not placed on the map.")
        else:
          state.log.add(sevInfo, name, name & " carries no source or receiver coordinates" &
            (if stations > 0: " (its traces name their stations): load its survey files " &
              "(SPS, P1) to place it on the map." else: "."))
    elif problems.len > 0:
      # the same words for the same folder once: a folder of files of one kind does not
      # say them again at every file
      let said = "unplaced: " & path.parentDir & ": " & problems.join("; ")
      if said notin state.saidPositions:
        state.saidPositions.incl said
        state.log.add(sevInfo, name, name & ": " & problems.join("; ") & ". They are left " &
          "off the map.")
  of loShotLog: discard # made with its log's job (`setShotLayer`), never posted as a layer
  of loSurveyFile:
    let dropped = state.droppedLoads.find(job)
    if dropped >= 0: # a cancelled import's: the map stays as it was
      state.droppedLoads.delete(dropped)
      return
    for i, p in state.opening:
      if p.job == job: # an open that found a survey file: no file to show
        let panel = p.panel
        state.opening.delete(i)
        if panel in [NoPanel, MainPanel]: state.chooseShown()
        break
    let failed = state.files.failed.find(path)
    if failed >= 0:
      state.files.failed.delete(failed)
      inc state.files.revision
    let later = state.survey.supersededBy(layer)
    if later >= 0:
      # a file of its kind asked after it is loaded already: the later of the two stays
      let winner = state.survey.layers[later].id
      let other = state.survey.layers[later].name
      let lost = layer.contents - state.survey.layers[later].contents
      let kinds = kindsText(layer.contents * state.survey.layers[later].contents)
      var said = name & " is not kept: " & other & ", asked after it, holds its " & kinds &
        " records, and one file of each kind is loaded at a time."
      let orphans = layer.contents - state.survey.held
      if orphans != {}: said.add " " & orphanText(name, layer.contents, orphans, "was not kept")
      state.log.add(sevWarning, name, said)
      template j: untyped = state.joining
      # (reached only with two interactive jobs running at once, which that lane does not
      # do now)
      if winner in j.added: # the import's: taken off at a cancel, this file is wanted then
        var at = -1
        for k in 0 ..< j.replaced.len:
          if j.replaced[k].by == winner: at = k
        if at < 0:
          j.replaced.add (winner, newSeq[SurveyLayer]())
          at = j.replaced.high
        # of the layers that hold a kind, the newest ask is the one put back at a cancel
        var newest = true
        var k = 0
        while k < j.replaced[at].layers.len:
          if j.replaced[at].layers[k].clashes(layer):
            if j.replaced[at].layers[k].order > layer.order: newest = false
            else:
              j.replaced[at].layers.delete k
              continue
          inc k
        if newest: j.replaced[at].layers.add move(layer)
      state.loaded(job, NoSurveyLayer)
      return
    let again = state.survey.findFile(path) >= 0
    let placedWords = coordWords(layer.placed, name, mapLoad = true)
    var text = "Loaded " & name & " (" & $layer.kind & ")" & (if again: " again" else: "") &
      ": " & layer.summary & "." & (if problems.len > 0: " " & problems.join("; ") & "." else: "")
    var lost = 0
    for c in layer.counts: lost += c.missing + c.zero + c.moved
    let wasKey = state.checkKey
    # An import's layer in place of the same file's keeps the one it
    # replaces until the import ends: a cancel or a failure puts it back.
    template j: untyped = state.joining
    let ours = j.loads.find(job) >= 0 or (job != NoJob and job == j.job)
    var replaced: seq[SurveyLayer] = @[]
    let nowHolds = layer.contents
    let id = state.survey.add(layer, replaced)
    state.adoptMapFile(origin, path)
    var orphaned = false
    let heldNow = state.survey.held
    for k in 0 ..< replaced.len: # by index: a layer is large
      template r: untyped = replaced[k]
      if r.path != path:
        text.add " It replaces " & r.name & ": one " & kindsText(r.contents * nowHolds) &
          " file is loaded at a time."
        let orphans = (r.contents - nowHolds) - heldNow
        if orphans != {}:
          orphaned = true
          text.add " " & orphanText(r.name, r.contents, orphans, "went with it")
    if ours and replaced.len > 0: j.replaced.add (id, move replaced)
    state.pruneDerived() # (an O file loaded: the survey's derivation serves no more)
    state.log.add(if lost > 0 or orphaned: sevWarning else: sevInfo, name, text)
    # An import's own read logs its placing lines once, when the import ends.
    if job == NoJob or job != state.joining.job:
      for (severity, words) in placedWords: state.log.add(severity, name, words)
    if state.checkLayer >= 0 and state.checkKey != wasKey:
      for s in state.sessions: # against the relation file now loaded
        if state.joining.job != NoJob and state.joining.session == s.id:
          state.joining.checkLater = true # its import checks it once, at its end
        elif state.joinedRelations(s.id) < 0: state.checkRecords(s)
    state.loaded(job, id)

proc notify(state: var AppState; severity: Severity; text: string)
proc reopen(state: var AppState; i: int; now: bool)
proc showAgain(state: var AppState; path: string)
proc showPath(state: var AppState; k: int; path: string; gather = 0; follow = false;
  by: CommandOrigin; asked = OpenChoice(); forced = false)
func isMadePath*(state: AppState; path: string): bool
proc dropAutoO(state: var AppState)
proc startJoin(state: var AppState; i: int; cmd: Command; carried = false)
proc dropKeys(state: var AppState; session: SessionId)

proc carryOf(state: AppState; s: Session): Carry =
  ## What `s`, an open file about to be replaced by the same file opened
  ## again, has that is to be kept.
  result = Carry(oldBase: s.base, count: s.len)
  for t in state.selection.selected:
    if t in s: result.selected.add t - s.base
  result.selected.sort()
  let j = state.joinedOf(s.id)
  if j >= 0: (result.joined, result.join) = (true, state.joins[j])
  for w in state.plots:
    if w.traces.len > 0 and w.traces[0] in s: result.plots.add w.id
  for w in state.spectra:
    if w.id != LiveSpectrum and w.traces.len > 0 and w.traces[0] in s: result.spectra.add w.id

proc carryOver(state: var AppState; c: Carry; i: int) =
  ## Puts what `c` kept on the file `sessions[i]`, which replaced the one it
  ## was taken from: with the same trace count, the selection, the join and
  ## the windows of its traces (at the new ids; an id that lay in another
  ## file is left where it is). A frozen window keeps the picture it had.
  ## With another trace count, none of them.
  ## Says in one line what was kept or dropped.
  let s = state.sessions[i]
  var kept, dropped: seq[string]
  let windows = c.plots.len + c.spectra.len
  let wordsOf = if windows == 1: "1 plot window" else: $windows & " plot windows"
  if c.selected.len > 0 or c.joined or windows > 0:
    if c.count == s.len:
      let shift = s.base - c.oldBase
      let old = c.oldBase ..< c.oldBase + c.count
      if c.selected.len > 0:
        var ids = newSeq[int](c.selected.len)
        for k, t in c.selected: ids[k] = s.base + t
        # the old ids are already gone (`closeSession`); other files' traces
        # and the map's points stay
        state.selection.select(ids, smAdd)
        kept.add "the selection"
      for id in c.plots:
        let w = state.findPlot(id)
        if w >= 0:
          # A window may mix this file's traces with another's: only this
          # file's ids move.
          for t in state.plots[w].traces.mitems:
            if t in old: t += shift
          inc state.plots[w].revision
          # Frozen: the picture it had stays. Asking again would recompute it.
          if not state.plots[w].frozen: discard state.askPlot(w)
      for id in c.spectra:
        let w = state.findSpectrum(id)
        if w >= 0:
          for t in state.spectra[w].traces.mitems:
            if t in old: t += shift
          inc state.spectra[w].revision
          discard state.askAgain(w)
      if windows > 0: kept.add wordsOf
      if c.joined:
        if state.importing:
          dropped.add "the survey join (an import is under way)"
        else:
          state.startJoin(i, Command(kind: ckJoin, joinFile: s.id, joinFiles: c.join.files,
            joinOptions: c.join.options, joinUnits: c.join.units, origin: coWindow),
            carried = true)
          kept.add "matching the survey again"
    else:
      if c.selected.len > 0: dropped.add "the selection"
      if c.joined: dropped.add "the survey join"
      for id in c.plots:
        let w = state.findPlot(id)
        if w >= 0:
          if not state.analysisReader.isNil: state.analysisReader.cancel(id)
          state.plots.delete w
      for id in c.spectra:
        let w = state.findSpectrum(id)
        if w >= 0:
          if not state.spectrumReader.isNil: state.spectrumReader.cancel(id)
          state.spectra.delete w
      if windows > 0: dropped.add wordsOf
  if kept.len > 0 or dropped.len > 0:
    var text = s.name & " opened again:"
    if kept.len > 0: text &= " kept " & kept.join(", ")
    if dropped.len > 0:
      text &= (if kept.len > 0: ";" else: "") & " dropped " & dropped.join(", ")
      if c.count != s.len:
        text &= " (it has " & plural(s.len, "trace") & ", it had " & plural(c.count, "trace") & ")"
    state.log.add(sevInfo, s.name, text & ".")

proc openAsItWas(state: var AppState; o: Pending) =
  ## The file was let go of to be shown again, and the reopen did not take:
  ## open it with the choice in force, so it is not left closed.
  let panel = if o.panel == NoPanel: MainPanel else: o.panel
  let k = state.findPanel(panel)
  if k >= 0: state.showPath(k, o.path, o.gather, by = o.by)

proc reopenFailed(state: var AppState; o: Pending; s: Session; why: string) =
  ## A reopen with options whose file did not open with traces: the file is
  ## as it was, the choice too (it is written only once a reopen is taken
  ## in), and the log says so once. One the watch already let go of is
  ## opened again as it was.
  var problems, errors = 0
  var first = ""
  for d in s.file.log:
    if d.severity in {sevError, sevFatal}:
      inc errors
      if first.len == 0: first = d.msg
    if d.severity >= sevWarning: inc problems
  let name = o.path.extractFilename
  let text = "Reopening " & name & " with " & choiceText(o.tried) & " failed: " & why &
    (if first.len > 0: " (" & first & (if problems > 1: "; and " & $(problems - 1) &
      " more problems" else: "") & ")" else: "") &
    (if o.revived: ". It is opened again as it was." else: ". It stays as it was.")
  state.log.add(sevError, name, text)
  state.notify(sevError, text)
  if o.revived:
    for p in state.opening.mitems:
      if p.job == o.job: p.unwanted = true
    state.openAsItWas(o)

proc ended(text: string): string =
  ## `text` as a sentence: a full stop when it has none.
  if text.len == 0: return
  if text[^1] in {'.', '!', '?'}: text else: text & "."

proc sayCorrelate(state: var AppState; text: string; failure = false) =
  ## Shows `text` on the status line, and logs it once until the reason changes.
  let text = ended(text)
  state.correlateNote = text
  if text.len == 0 or text == state.correlateSaid: return
  state.correlateSaid = text
  state.log.add(if failure: sevWarning else: sevInfo, "correlate", text)

proc derivedShown(state: AppState; path: string): bool =
  ## Whether the Seismic window shows a derived view of the file at `path`.
  let k = state.findPanel(MainPanel)
  if k < 0: return false
  let i = state.shownFile(k)
  i >= 0 and state.sessions[i].derived and state.sessions[i].diskPath == diskOf(path)

proc originIndex(state: AppState; path: string): int =
  ## The open raw session of the file at `path`; -1 when it is not open.
  result = -1
  let path = diskOf(path)
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: return j

proc showRawOf(state: var AppState; path: string) =
  ## Shows the raw session of `path` in the Seismic window, keeping its gather.
  let path = diskOf(path)
  let k = state.findPanel(MainPanel)
  if k < 0: return
  let i = state.originIndex(path)
  if i < 0 or state.shownFile(k) == i: return
  var gather = 0
  if state.panels[k].layers.len > 0: gather = state.panels[k].layers[0].source.gather
  state.showReplacing(k, state.sessions[i].id, gather)

proc dropHold(state: var AppState) =
  ## Cancels the correlation running and keeps its hold until the job ends.
  if state.correlate.isNil: return
  if state.correlate.job != NoJob: discard state.jobs.cancel(state.correlate.job)
  state.correlateRetired.add state.correlate
  state.correlate = nil

proc discardHold(state: var AppState; hold: CorrelateHold) =
  ## Lets go of a result that will not be shown. The file is closed on the closer's thread.
  if hold.isNil: return
  if not hold.result.opened.isNil:
    var opened = hold.result.opened
    hold.result.opened = nil
    state.release(opened)

type
  RefPlan = object
    why: string
    refId: string
    load: CorrelateLoad
    marked: seq[AuxMark]
    notes: seq[string]

func projectAuxMarks*(state: AppState): seq[AuxMarkEntry] =
  ## The auxiliary positions marked for correlation, in effect; none when no
  ## project is open.
  if state.auxOverlay.on: state.auxOverlay.value
  elif state.inProject: state.project.doc.auxMarks
  else: @[]

func marksKey(marked: openArray[AuxMark]): string =
  ## The marks a correlation was made with, as text: a change of a mark is a change of the key.
  for m in marked: result.add "|" & $m.trace & ":" & $m.shiftMs

func madeWith(refId: string; marked: openArray[AuxMark]): bool =
  ## Whether correlation key `refId` was made with `marked` (the marks follow the reference's id).
  let key = marksKey(marked)
  if key.len == 0: return '|' notin refId
  refId.endsWith(key)

proc planReferenceOf(state: AppState; i: int): RefPlan =
  ## The chosen reference as a correlation takes it, or why it cannot. Reads no file.
  let s = state.sessions[i]
  let picked = markedAuxiliaries(s.filePtr, s.gathers, s.records,
    state.editsAt(s.path).auxMarks, state.projectAuxMarks)
  result.marked = picked.marked
  result.notes = picked.notes
  result.load.pilotTrace = -1
  if state.chosenRef.len == 0:
    result.why = NoReferenceChosen
    return
  if not state.refsLoaded:
    result.why = "The reference archive has not been read"
    return
  let e = state.refs.findId(state.chosenRef)
  if e < 0:
    result.why = referenceGone(state.chosenRef)
    return
  let entry = state.refs.entries[e]
  result.refId = entry.id
  if entry.missing or entry.blocked:
    result.why = referenceGone(entry.name)
    return
  if entry.isPilot:
    let k = state.findPanel(MainPanel)
    var gather = 0
    if k >= 0 and state.panels[k].layers.len > 0:
      gather = state.panels[k].layers[0].source.gather
    let rule = entry.pilotRuleOf
    let edits = state.editsAt(s.path)
    let picked = s.pilotOfRecord(gather, rule, edits,
      state.traceRules)
    if picked.trace < 0:
      result.why = if picked.problem.len > 0: picked.problem else: "this record has no recorded reference and no aux reference"
      return
    result.load = CorrelateLoad(pilotTrace: picked.trace, pilot: rule,
      flip: state.reversedOwnOrRule(s, picked.trace), shiftMs: edits.shiftOf(picked.trace),
      record: picked.record)
    return
  let dt = markedDtMs(s.filePtr, result.marked)
  let refMs = if entry.intervalUs > 0 and entry.intervalUs < Inf: entry.intervalUs / 1000.0
              else: NaN
  if refMs > 0 and dt > 0 and not sameInterval(refMs, dt):
    result.why = intervalRefusal(refMs, dt)
    return
  if entry.file.len == 0 or state.refsHome.len == 0:
    result.why = referenceGone(entry.name)
    return
  result.load = CorrelateLoad(refPath: state.refsHome / entry.file, pilotTrace: -1)

proc planReference(state: AppState; i: int): RefPlan =
  ## `planReferenceOf`, its `refId` also naming the marks, so a change of a mark is a new
  ## correlation.
  result = state.planReferenceOf(i)
  result.refId.add marksKey(result.marked)

proc startCorrelate(state: var AppState; originIndex: int; keepView: bool) =
  ## Correlates open raw session `originIndex` with the chosen reference.
  ## `keepView`: leave a derived view of that file shown until the new one is ready.
  if not state.correlateOn: return
  if originIndex notin 0 ..< state.sessions.len: return
  let s = state.sessions[originIndex]
  if s.derived: return
  var already = false
  try:
    already = alreadyCorrelated(s.filePtr)
  except SegTruncatedError as e:
    if not keepView or not state.derivedShown(s.diskPath): state.showRawOf(s.diskPath)
    state.sayCorrelate(s.name & ": " & readProblem(e), failure = true)
    return
  if already:
    state.showRawOf(s.diskPath)
    state.sayCorrelate(s.name & " is already correlated (its header says so): shown as it is")
    return
  let plan = state.planReference(originIndex)
  if plan.why.len > 0:
    # A view made with other marks, and no new one can be made: left as a failed
    # correlation is (raw, off). The same marks keep the view (the archive may still be loading).
    let viewStale = state.derivedShown(s.diskPath) and
      not madeWith(state.correlateRef, plan.marked)
    let jobStale = not state.correlate.isNil and state.correlate.origin == s.diskPath and
      not madeWith(state.correlate.refId, plan.marked)
    if viewStale or jobStale:
      state.correlateOn = false
      state.dropHold()
      state.showRawOf(s.diskPath)
    elif not keepView or not state.derivedShown(s.diskPath):
      state.showRawOf(s.diskPath)
    state.sayCorrelate(plan.why)
    return
  if not state.correlate.isNil and state.correlate.origin == s.diskPath and
      state.correlate.refId == plan.refId:
    return
  if state.correlateRef == plan.refId:
    var derived = -1
    for j, x in state.sessions:
      if x.derived and x.diskPath == s.diskPath: derived = j
    if derived >= 0:
      let k = state.findPanel(MainPanel)
      if k >= 0 and not (keepView and state.shownFile(k) == derived):
        var gather = 0
        if state.panels[k].layers.len > 0: gather = state.panels[k].layers[0].source.gather
        state.showReplacing(k, state.sessions[derived].id, gather)
      state.correlateNote = ""
      return
  state.dropHold()
  inc state.correlateGen
  let hold = CorrelateHold(origin: s.diskPath, refId: plan.refId, gen: state.correlateGen,
    job: NoJob)
  var ask = CorrelateAsk(file: s.filePtr, path: s.diskPath, marked: plan.marked,
    markNotes: plan.notes)
  let load = plan.load
  let slot = addr hold.result
  let job = state.jobs.submit(JobSpec(title: "Correlate " & s.diskPath.extractFilename,
    lane: jlBackground, reads: @[s.diskPath], auto: true),
    correlateOrView(ask, load, state.correlateLimit, slot))
  hold.job = job
  state.correlate = hold
  state.correlateNote = ""

proc openHeld(state: var AppState; path: string) =
  ## Opens `path` again without showing it, then correlates it. The derived view stays
  ## until the new one is ready. An origin already open is correlated at once.
  let i = state.originIndex(path)
  if i >= 0:
    state.startCorrelate(i, keepView = true)
    return
  for o in state.opening.mitems:
    if o.path == path and not o.unwanted:
      o.hold = true
      o.panel = NoPanel
      return
  let job = state.jobs.submit(JobSpec(title: "Open " & path.extractFilename,
    lane: jlInteractive, reads: @[path]), openFileWork(path, state.inbox.poster,
    indexCacheFile(state.indexCache, path), lines = state.settings.join,
    choice = state.openChoiceOf(path), pair = state.pairArgOf(path),
    place = state.placeOf(path)))
  state.opening.add Pending(job: job, path: path, panel: NoPanel, hold: true,
    by: state.openedBy.getOrDefault(path))

proc stopCorrelate(state: var AppState) =
  ## Turns correlation off: the raw record is shown and the derived view is closed.
  state.correlateOn = false
  state.correlateNote = ""
  state.dropHold()
  let k = state.findPanel(MainPanel)
  if k < 0: return
  let i = state.shownFile(k)
  if i < 0 or not state.sessions[i].derived: return
  let id = state.sessions[i].id
  state.showRawOf(state.sessions[i].diskPath)
  state.closeIfUnused(id)

proc followLeap(state: var AppState)

proc warnStatedCrs(state: var AppState; s: Session) =
  ## One warning per file and run when none of the systems the file's headers state (a code
  ## each) is the project's: its coordinates are used as they are. Decided from what the
  ## open job read (`Session.crs`); nothing is read or transformed here.
  if state.project.dir.len > 0 and state.project.doc.crs.isSome and s.crs.epsg > 0 and
      not s.derived and s.path notin state.crsWarned:
    let target = state.project.doc.crs.get
    let stated = "EPSG:" & $s.crs.epsg
    if target.code.len > 0 and normalCode(target.code) != stated and
        not s.crs.others.anyIt("EPSG:" & $it == normalCode(target.code)):
      state.crsWarned.incl s.path
      func label(name, code: string): string =
        (if name.len > 0: name & " (" & code & ")" else: code)
      state.log.add(sevWarning, s.name, s.name & "'s headers state " &
        label(s.crs.name, stated) & "; the project is in " & label(target.name, target.code) &
        ". The file's coordinates are used as they are, not transformed.")

proc adopt(state: var AppState; s: sink Session; job: JobId) =
  ## Takes in a file an open job opened, and shows its first gather (or the
  ## gather the open asks for) in the panel the open was for (the main panel
  ## unless `ckShowFile` named another); drops it when no longer wanted, and
  ## when "Follow the latest" opened it and it is not whole yet.
  var panel = MainPanel
  var replacing = false # `ckShowFile`: in place of the file the panel shows
  var gather = 0
  var follow = false
  var by = coWindow
  var holdOpen = false # opened so a correlation can run again: not shown raw
  var reopened = -1 # `opening[reopened]`: a reopen with options
  for j, p in state.opening:
    if p.job == job:
      if p.unwanted: # another file was chosen meanwhile
        state.release(s)
        return
      if p.panel != NoPanel: (panel, replacing) = (p.panel, true)
      (gather, follow, by, holdOpen) = (p.gather, p.follow, p.by, p.hold)
      if p.reopened: reopened = j
  var carry = Carry()
  var swap = false
  if reopened >= 0:
    let o = state.opening[reopened]
    let bad = if s.file.kind == skUnknown: "it is not read as a SEG-Y, SEG-D or SEG-2 file"
              elif s.len == 0: "read so it has no traces"
              else: ""
    if bad.len > 0:
      state.reopenFailed(o, s, bad)
      state.release(s) # nothing else has it
      if panel == MainPanel: state.chooseShown()
      return
    var old = -1
    for j, x in state.sessions:
      if x.path == s.path: old = j
    if o.replacesOpen and old < 0 and not o.revived:
      # Closed before this open arrived, and nothing asked to show it again:
      # the close stands. Not swapped, so the job's end says nothing of an
      # open that was not taken in.
      state.release(s)
      if panel == MainPanel: state.chooseShown()
      return
    # Opened: takes the open file's place, which lets go of its panels. The
    # file's shots are read again, as the options say. The choice is in force
    # only now.
    state.opening[reopened].swapped = true
    if o.tried.isDefault: state.openChoices.del o.path
    else: state.openChoices[o.path] = o.tried
    state.log.add(sevInfo, s.name, s.name & " is opened again" & (if o.tried.isDefault:
      " with the defaults." else: ": " & choiceText(o.tried) & "."))
    state.shots.forget(state.survey, @[s.path])
    state.shots.listedRev = -1
    if old >= 0:
      swap = true
      carry = state.carryOf(state.sessions[old])
      state.reopen(old, now = false)
      for r in state.reopens: # the first panel that showed it gets it, at its record
        if r.path == s.path:
          (panel, replacing, gather) = (r.panel, true, r.gather)
          break
  if follow and s.file.kind != skUnknown and filejobs.endsEarly(s.file):
    # Not shown early: it ends before its last trace. Shown when it changes and is whole.
    state.mark(s.path, short = true, seen = false)
    state.log.add(sevInfo, s.name, s.name & " is not shown yet: it ends before its last " &
      "trace, so it is still being written (or was cut short). It is shown once it has " &
      "changed and is whole; click it in Files to see it as it is.")
    if panel == MainPanel: state.chooseShown()
    state.release(s) # nothing else has it
    return
  if s.file.kind == skUnknown:
    state.log.add(s.file.log, s.name)
    state.log.add(sevError, s.name, s.name & " is not a SEG-Y, SEG-D or SEG-2 file, " &
      "so it was not opened.")
    if panel == MainPanel:
      state.failed(s.path)
      state.chooseShown()
    state.release(s) # nothing else has it
    return
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  if s.isSignature:
    state.log.add(sevInfo, "open", signatureOpened(s.name, s.signature, s.len))
    for w in s.signature.warnings: state.log.add(sevWarning, s.name, w)
    for w in s.signature.notes: state.log.add(sevInfo, s.name, w)
  else:
    state.log.add(s.file.log, s.name)
    state.log.add(sevInfo, "open", "Opened " & s.name & ": " & plural(s.len, "trace") &
      " in " & plural(s.gathers.len, "gather") &
      (if s.file.fromCache: " (index from the cache)." else: "."))
    state.warnStatedCrs(s)
  if s.zeroKept > 0:
    state.log.add(sevInfo, s.name, plural(s.zeroKept, "trace") & " with field record number " &
      "0 " & (if s.zeroKept == 1: "was" else: "were") & " kept with the record before " &
      (if s.zeroKept == 1: "it" else: "them") & ".")
  gather = if s.gathers.len == 0: -1 else: clamp(gather, 0, s.gathers.high)
  if not s.derived:
    state.change(by, st):
      st.recentFiles.addRecent(s.path, MaxRecent)
      st.recentFolders.addRecent(s.path.parentDir, MaxRecent)
    state.openedBy[s.path] = by
  state.identify(s)
  let path = s.diskPath
  let short = filejobs.endsEarly(s.file)
  state.onDiskSaid.del path
  state.sessions.add s
  if not state.sessions[^1].isSignature and
      state.sessions[^1].leapRead != state.leapGen:
    let id = state.sessions[^1].id
    if id notin state.leapQueue: state.leapQueue.add id
    state.followLeap()
  if state.surveyMatchable:
    state.project.queue.add id # matched to the project's survey (`followProject`)
  elif not s.isSignature and not s.noSeismic and state.stationMoves.len > 0:
    state.enqueueMoves(id)
  if not state.sessions[^1].isSignature: # (a signature file has no place on the map)
    state.readPositions(state.sessions[^1])
  if state.checkLayer >= 0: state.checkRecords(state.sessions[^1], retry = true)
  state.watchOpen()
  let k = state.findPanel(panel)
  if holdOpen and state.correlateOn:
    state.startCorrelate(state.sessions.high, keepView = true)
  elif holdOpen:
    # The toggle was turned off before this open finished: show the raw file.
    state.show(MainPanel, id, gather)
    state.choose(path)
    state.mark(path, short, seen = true)
  elif replacing and k >= 0: state.showReplacing(k, id, gather)
  else: state.show(MainPanel, id, gather)
  if not holdOpen and panel == MainPanel and state.correlateOn and
      not state.sessions[^1].isSignature:
    state.startCorrelate(state.sessions.high, keepView = false)
  if panel == MainPanel:
    state.choose(path)
    state.mark(path, short, seen = true)
  if state.jump.path == path and k >= 0: # a message's trace, asked for before the file opened
    state.showTrace(k, state.sessions.high, state.jump.trace, state.jump.record)
    state.jump = ("", -1, -1)
  if swap:
    state.showAgain(path) # the other panels that showed the file
    state.carryOver(carry, state.sessions.high)

proc adoptDerived*(state: var AppState; s: sink Session) =
  ## Shows a session already bound with `asDerived` in the main panel. The
  ## file on disk stays open. Not identified, not added to the recent files,
  ## and not watched under its own path. A derived view of that file already
  ## open is closed once this one is shown.
  if s.isNil or not s.derived: return
  let origin = s.diskPath
  var previous = NoSession
  for x in state.sessions:
    if x.derived and x.diskPath == origin: previous = x.id
  var gather = 0
  let k = state.findPanel(MainPanel)
  if k >= 0 and state.panels[k].layers.len > 0:
    let shown = state.shownFile(k)
    if shown >= 0 and state.sessions[shown].diskPath == origin:
      gather = state.panels[k].layers[0].source.gather
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  gather = if s.gathers.len == 0: -1 else: clamp(gather, 0, s.gathers.high)
  state.sessions.add s
  state.watchOpen()
  if k >= 0: state.showReplacing(k, id, gather)
  state.choose(origin)
  if previous != NoSession: state.closeIfUnused(previous)

func surveyLengthUnit(state: AppState): SurveyUnit

proc takeGathered(state: var AppState; m: sink Msg) =
  ## A receiver gather job's answer: its sentence is said, and its session, when there is one,
  ## is shown in the main panel in place of what it showed. An answer of a job that is not
  ## the one wanted (a newer gather asked for since) is dropped.
  var s = move m.gathered
  if m.job != state.gatherJob:
    state.release(s)
    return
  state.log.add(if s.isNil: sevWarning else: sevInfo, "receiver gather", m.gatherSaid)
  if s.isNil: return
  let id = SessionId(state.nextFile)
  inc state.nextFile
  s.register(id, state.nextBase)
  state.nextBase += s.len
  state.sessions.add s # (no identity, edits, recent file or map position: it is no file)
  state.watchOpen()
  let k = state.findPanel(MainPanel)
  if k >= 0: state.showReplacing(k, id, 0)

proc startReceiverGather(state: var AppState; cmd: Command) =
  ## `ckReceiverGather`: has a job collect the trace of one receiver station from every
  ## seismic file the Files window lists, into a session held in memory.
  if state.gatherJob != NoJob:
    state.ignore(cmd, GatherRunning)
    return
  if cmd.gatherComponent notin AnyComponent .. 255:
    state.ignore(cmd, "a component is a number from 0 to 255, or -1 for any")
    return
  if cmd.gatherComponent != AnyComponent and cmd.gatherFamily == sfNotGiven and
      cmd.gatherKind == ckOther:
    state.ignore(cmd, GatherNoSensor)
    return
  if state.project.survey == srKeeping and not state.project.geometry.isNil:
    # a first import, a new project made with the map's survey, or "Update survey" on one
    # already loaded: the survey is being copied in
    state.ignore(cmd, GatherSurveyUpdating)
    return
  if (state.importing and not state.joining.auto) or
      state.project.survey in {srLoading, srKeeping} or state.loading.anyIt(it.session == NoSession):
    state.ignore(cmd, GatherSurveyLoading)
    return
  # the survey that places the recorded fold's traces: the survey files loaded on the map
  var relations: ref SurveyGeometry = nil
  var stations: array[PointRole, GatherStations]
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile:
      if relations.isNil and l.xRuns > 0: relations = l.relations
      for r in PointRole:
        template p: untyped = l.points[r]
        for k in 0 ..< p.len:
          if p.station[k].known:
            stations[r].stations.add p.station[k]
            stations[r].xs.add p.index.x(k)
            stations[r].ys.add p.index.y(k)
  var ask = GatherAsk(line: cmd.gatherLine, point: cmd.gatherPoint,
    component: cmd.gatherComponent, sensor: TraceSensor(family: cmd.gatherFamily,
      kind: cmd.gatherKind, component: cmd.gatherComponent),
    relations: (if relations.isNil: nil else: addr relations[]), stations: stations,
    options: (if state.inProject: state.project.doc.options else: state.settings.join),
    moves: state.stationMoves, rules: state.traceRules,
    cacheDir: state.indexCache,
    surveyNotLoaded: state.inProject and state.project.doc.hasSurvey and
      state.project.geometry.isNil, projectUnit: state.surveyLengthUnit)
  for i in 0 ..< state.fileList.entries.len:
    if state.fileList.entries[i].kind in SeismicKinds - SignatureFileKinds:
      let kills = state.editsAt(state.fileList.entries[i].path).shown.lists[teKilled]
      ask.files.add GatherFile(path: state.fileList.entries[i].path,
        size: state.fileList.entries[i].size, kills: kills)
  if ask.files.len == 0:
    state.ignore(cmd, GatherNoFiles)
    return
  state.gatherJob = state.jobs.submit(gatherSpec(ask), gatherWork(ask, state.inbox.poster))
  if not relations.isNil: # (the work reads them through a pointer)
    state.batchSurvey.held.add (state.gatherJob, relations)

proc notePicks(state: var AppState; origin: string) =
  ## Once, that first-break picks of this file are not drawn on the correlated record.
  if state.picksSaid: return
  var ids: seq[SessionId] = @[]
  for s in state.sessions:
    if s.diskPath == origin: ids.add s.id
  for b in state.breaks:
    if b.key.file in ids and b.picked > 0:
      state.picksSaid = true
      state.sayCorrelate(
        "First-break picks were made on the raw record and are not drawn on the correlated record")
      return

proc takeCorrelate(state: var AppState; job: JobInfo): bool =
  ## A correlation job ended. True when `job` was one: a stale or cancelled result is
  ## dropped, a failure turns the toggle off, and a result is shown.
  var hold: CorrelateHold = nil
  var current = false
  if not state.correlate.isNil and state.correlate.job == job.id:
    hold = state.correlate
    state.correlate = nil
    current = true
  else:
    var kept: seq[CorrelateHold] = @[]
    for h in state.correlateRetired:
      if h.job == job.id: hold = h
      else: kept.add h
    if not hold.isNil: state.correlateRetired = kept
  if hold.isNil: return false
  result = true
  let stale = not current or not state.correlateOn or hold.gen != state.correlateGen or
    job.state == jsCancelled or hold.result.cancelled
  if stale:
    state.discardHold(hold)
    return
  if job.state != jsDone or not hold.result.ok or
      (hold.result.opened.isNil and not hold.result.onDemand):
    let why = if hold.result.failure.len > 0: hold.result.failure
              elif job.error.len > 0: job.error
              else: "the correlation failed"
    state.correlateOn = false
    state.sayCorrelate(why, failure = true)
    state.showRawOf(hold.origin)
    state.discardHold(hold)
    return
  var opened = hold.result.opened
  hold.result.opened = nil
  if hold.result.onDemand:
    let raw = state.originIndex(hold.origin)
    if raw < 0:
      state.discardHold(hold)
      return
    state.sayCorrelate("Correlated on demand: the correlated copy would be " &
      formatSize(hold.result.estimate, includeSpace = true) &
      ", more than fits in memory at once")
    opened = asCorrelatedView(state.sessions[raw], hold.result.view)
  else:
    opened.asDerived()
  state.correlateRef = hold.refId
  for line in hold.result.lines:
    state.log.add(sevInfo, "correlate", ended(line))
  state.adoptDerived(opened)
  state.notePicks(hold.origin)
  state.discardHold(hold)

proc closeDerivedOf(state: var AppState; path: string) =
  ## The held reopen of `path` failed or was cancelled: the correlated picture
  ## has no raw session under it, so it is closed.
  var i = -1
  for j, s in state.sessions:
    if s.derived and s.diskPath == path: i = j
  if i < 0: return
  state.closeSession(i, quiet = true)
  let name = path.extractFilename
  state.log.add(sevWarning, name, name & ": the correlated view was closed because " &
    "the file changed.")

proc endOpening(state: var AppState; i: int; how: JobState; error = "") =
  ## Says how open job `opening[i]` ended, and forgets it. An open no longer
  ## wanted ends quietly. A held reopen (no panel) that fails or is cancelled
  ## closes the derived view and shows the same failure a shown file would.
  let o = state.opening[i]
  let p = o.path
  let name = p.extractFilename
  state.opening.delete(i)
  if o.unwanted or o.swapped: return
  case how
  of jsFailed:
    # (a signature file's refusal is a sentence of its own, naming the file)
    let said = if error.startsWith(name & " "): error else: "Cannot open " & p & ": " & error
    if o.reopened and o.revived:
      state.log.add(sevError, name, said & ". It is opened again as it was.")
      state.openAsItWas(o)
    else:
      state.log.add(sevError, name, said)
  of jsCancelled: state.log.add(sevInfo, name, "Opening " & name & " was cancelled.")
  else: discard # done: `adopt` took the file
  if how in {jsFailed, jsCancelled} and (o.panel == MainPanel or o.hold):
    if o.hold: state.closeDerivedOf(p)
    if how == jsFailed: state.failed(p)
    state.chooseShown()

proc notify(state: var AppState; severity: Severity; text: string) =
  ## A brief notice for the frontend to show: a background job ended.
  state.notices.add Notice(severity: severity, text: text, serial: state.nextNotice)
  inc state.nextNotice
  if state.notices.len > MaxNotices: state.notices.delete(0)

# ------------------------------------------------------------------ join --

proc finishImport(state: var AppState)

func knownDatumless(state: AppState; path: string): bool =
  ## Whether survey file `path` is already known to give latitude and longitude and to name
  ## no datum, with a project system set and no system chosen for it. A file not yet read is
  ## not known here: the UI thread does not read it.
  if state.mapCrs.isNone or state.placeOfSurvey(path).source.isSome: return false
  let i = state.survey.findFile(path)
  if i < 0: return false
  template l: untyped = state.survey.layers[i]
  l.origin == loSurveyFile and l.headLatLon and l.headCrs.epsg == 0 and
    l.headCrs.datumEpsg == 0 and l.headCrs.datum.len == 0

proc startJoin(state: var AppState; i: int; cmd: Command; carried = false) =
  ## `ckJoin`, the survey import. With an open file `sessions[i]`, the files
  ## are read once, on a job (`joinReadWork`), while the plot goes on reading
  ## the file: those not on the map yet, read with other line names, or not
  ## placed into the project's system as it is now, are put on it from what
  ## that read reads, each placed as a map load places them. A file already
  ## known to give latitude and longitude and to name no datum is refused
  ## first, in the map load's words, and the job is not started; one not yet
  ## read is refused by that job, in the same words, before a point is added.
  ## A relation file on the map as it is now is not read again (its records
  ## are used where they are), and what matching them to its traces does is
  ## worked out. With none (`i` -1), the survey is put on the map only: its
  ## SPS and P1 files not on it yet are loaded, as File > Open loads them
  ## (`loadSurvey`).
  var files: seq[JoinFile]
  var reads = if i >= 0: @[state.sessions[i].path] else: @[]
  for f in cmd.joinFiles:
    if f.path.len > 0:
      var c = f
      c.path = canonical(f.path)
      # the O file the program made is not one of the files chosen: it is made again
      if c.path notin reads and not (cmd.joinFiles.len > 1 and state.isMadePath(c.path)):
        reads.add c.path
        files.add c
  if files.len == 0:
    state.ignore(cmd, "no survey file was named")
    return
  # the O file of the survey before is stale: this import plans its own
  if not carried and keeps(cmd.origin): state.dropAutoO()
  # one file of each kind: of two the list names, the later is used (as far as the file list
  # says what a file holds; the rest is decided as their layers come)
  var taken: set[SurveyContent] = {}
  var unused = newSeq[bool](files.len)
  for k in countdown(files.high, 0):
    let kinds = state.contentsListed(files[k].path)
    if kinds * taken != {}:
      unused[k] = true
      state.log.add(sevWarning, "survey", files[k].path.extractFilename & " is left out of the " &
        "import: a later file in the list holds its " & kindsText(kinds * taken) & " records.")
    else: taken = taken + kinds
  if true in unused:
    var left: seq[JoinFile] = @[]
    for k, f in files:
      if not unused[k]: left.add f
    files = left
    reads = if i >= 0: @[state.sessions[i].path] else: @[]
    for f in files: reads.add f.path
  var orders: seq[tuple[path: string; order: int]] = @[]
  var loads: seq[JobId]
  var layers = newSeq[bool](files.len) # made by the import's read (a file open)
  var reuse = newSeq[ptr SurveyGeometry](files.len)
  var reused: seq[ref SurveyGeometry]
  var places = newSeq[FilePlace](files.len)
  for k, f in files:
    # Not on the map yet, read with other line names, or not placed as it would be now.
    let place = state.placeOfSurvey(f.path)
    places[k] = place
    let l = state.survey.findFile(f.path)
    let asNow = l >= 0 and state.survey.layers[l].readAs(cmd.joinOptions) and
      state.survey.layers[l].placedAs(place)
    if f.kind != jkCsv and not asNow and not state.surveyLoading(f.path):
      if i >= 0:
        layers[k] = true # its layer is made from what the join reads
        inc state.loadSerial
        orders.add (f.path, state.loadSerial)
      else:
        state.loadSurvey(f.path, quiet = true, lines = cmd.joinOptions)
        if state.loading.len > 0 and state.loading[^1].path == f.path:
          loads.add state.loading[^1].job
    elif SharedRelations and f.kind == jkSps and l >= 0 and not cmd.joinOptions.multiComponent:
      # A relation file on the map as it is now: the join uses its records
      # where they are, and does not read it again.
      template layer: untyped = state.survey.layers[l]
      let e = state.files.find(f.path)
      if layer.relationRuns > 0 and layer.points[prSource].len + layer.points[prReceiver].len +
          layer.counts[prSource].given + layer.counts[prReceiver].given == 0 and
          layer.readAs(cmd.joinOptions) and e >= 0 and
          state.files.entries[e].size == layer.size and
          state.files.entries[e].modified == layer.modified:
        reuse[k] = addr layer.relations[]
        reused.add layer.relations
  if i < 0:
    state.joining = Joining(name: "the map", files: files, options: cmd.joinOptions,
      units: cmd.joinUnits, loads: loads, waits: true, outcome: joMapOnly, by: cmd.origin, words: @[
      "No seismic file is open, so no trace was matched: open one and import the survey " &
      "again to match it."])
    state.log.add(sevInfo, "survey", "Importing the survey (" & fileNames(files) & "): no " &
      "seismic file is open, so it is put on the map only.")
    if loads.len == 0: state.finishImport()
  else:
    for f in files:
      if f.kind != jkCsv and state.knownDatumless(f.path):
        let name = f.path.extractFilename
        let sentence = noDatumWords(name)
        let s = state.sessions[i]
        state.log.add(sevError, name, "Cannot load " & f.path & ": " & sentence & ".")
        state.joinReport = JoinReport(serial: state.joinReport.serial + 1, session: s.id,
          name: s.name, outcome: joFailed, words: @[sentence])
        return
    let s = state.sessions[i]
    let job = state.jobs.submit(JobSpec(title: "Import the survey for " & s.name,
      lane: jlInteractive, reads: reads), joinReadWork(s.filePtr, s.id, files, cmd.joinOptions,
      state.inbox.poster, layers, reuse, places))
    state.joining = Joining(job: job, step: jpReading, session: s.id, path: s.path,
      name: s.name, files: files, options: cmd.joinOptions, units: cmd.joinUnits, loads: loads,
      orders: orders, reused: reused, by: cmd.origin, carried: carried)
    state.log.add(sevInfo, s.name, "Importing the survey (" & fileNames(files) & ") for " &
      s.name & ".")

proc pauseReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## join that needs it to itself; their tiles stay drawn meanwhile.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.joining.paused:
        state.joining.paused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc resumeReaders(state: var AppState) =
  ## The panels the join paused show their file again: the same gather at
  ## the same scales, the tiles from before drawn until the first new one
  ## (made from the joined keys) comes.
  for id in state.joining.paused:
    let k = state.findPanel(id)
    let i = if k >= 0: state.shownFile(k) else: -1
    if i >= 0:
      template p: untyped = state.panels[k]
      let s = state.sessions[i]
      let g = p.layers[0].source.gather
      if p.laidOut and p.layout.traces > 0 and not state.readers[k].isNil and
          g in 0 ..< s.gathers.len and state.jobs.hold(s.path):
        if p.view.traces.width > 0:
          p.carry = p.view
          p.carryLayout = p.layout
        inc p.requestGen
        p.sourceGen = p.requestGen
        p.samplesGen = p.requestGen # the first new tile replaces those from before
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id,
          path: s.path, size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order))
      else:
        state.newSource(k)
  state.joining.paused.setLen 0

proc pauseMoveReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## station-move job that needs it to itself; their tiles stay drawn meanwhile.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.movesPaused:
        state.movesPaused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc resumeMoveReaders(state: var AppState) =
  ## The panels the station-move job paused show their file again: the same
  ## gather at the same scales, the tiles from before drawn until the first
  ## new one (made from the moved keys) comes.
  for id in state.movesPaused:
    let k = state.findPanel(id)
    let i = if k >= 0: state.shownFile(k) else: -1
    if i >= 0:
      template p: untyped = state.panels[k]
      let s = state.sessions[i]
      let g = p.layers[0].source.gather
      if p.laidOut and p.layout.traces > 0 and not state.readers[k].isNil and
          g in 0 ..< s.gathers.len and state.jobs.hold(s.path):
        if p.view.traces.width > 0:
          p.carry = p.view
          p.carryLayout = p.layout
        inc p.requestGen
        p.sourceGen = p.requestGen
        p.samplesGen = p.requestGen # the first new tile replaces those from before
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id,
          path: s.path, size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order))
      else:
        state.newSource(k)
  state.movesPaused.setLen 0

proc onTheMap(state: AppState; files: openArray[JoinFile]): string =
  ## What of the survey files `files` is on the map now, in a sentence.
  var counts: array[PointRole, int]
  var names, tables: seq[string]
  for f in files:
    if f.kind == jkCsv: tables.add f.path.extractFilename
    else:
      let i = state.survey.findFile(f.path)
      if i >= 0:
        names.add f.path.extractFilename
        for r in PointRole: counts[r] += state.survey.layers[i].points[r].len
  result = if names.len == 0: "No point of the survey files is on the map."
    else: "On the map: " & plural(counts[prSource], "source point") & " and " &
      plural(counts[prReceiver], "receiver point") & " (" & names.join(", ") & ")."
  if tables.len > 0:
    result.add " " & (if tables.len == 1: "The CSV table " else: "The CSV tables ") &
      tables.join(", ") & (if tables.len == 1: " is" else: " are") & " matched to the " &
      "traces but not drawn on the map yet."

proc keepImport(state: var AppState)
proc planO(state: AppState; j: Joining): AutoOPlan
proc makeO(state: var AppState; plan: AutoOPlan)
proc dropUnderlays(state: var AppState)
proc loadProjectUnderlays(state: var AppState)
proc followMap(state: var AppState)

proc finishImport(state: var AppState) =
  ## The import ends once its match is over and its files are on the map:
  ## what it did, the points on the map and the traces matched, is said in
  ## the log and kept for the dialog. The user's import while a project is
  ## open is kept in the project (`keepImport`).
  template j: untyped = state.joining
  let plan = state.planO(j)
  if not j.auto: state.keepImport()
  var words = j.words
  if j.outcome != joCancelled and j.outcome != joFailed and not j.auto:
    words.insert(state.onTheMap(j.files), 0)
  let i = state.findSession(j.session)
  let unmatched = if j.outcome == joJoined: j.plan.unmatched.len else: 0
  case j.outcome
  of joJoined, joNothing:
    # A carried rematch that matched nothing is the drop line below, once:
    # not this line as well.
    if i >= 0 and not (j.carried and j.outcome == joNothing):
      let s = state.sessions[i]
      state.log.add(if j.outcome == joNothing: sevWarning else: sevInfo, s.name,
        (if j.outcome == joNothing: "The survey matches none of the traces of " & s.name
          elif j.auto: "Matched " & s.name & " to the project's survey, without reading a " &
            "survey file"
          else: "Survey imported for " & s.name) & " (" & fileNames(j.files) & "): " &
        words.join(" "))
  of joMapOnly:
    state.log.add(sevInfo, "survey", "Survey imported (" & fileNames(j.files) & "): " &
      words.join(" "))
  of joCancelled:
    if not j.carried and words.len > 0: state.log.add(sevInfo, j.name, words[0])
  of joFailed:
    if not j.carried and words.len > 0: state.log.add(sevError, j.name, words[0])
  of joNone: discard
  if j.carried:
    case j.outcome
    of joJoined:
      state.log.add(sevInfo, j.name, j.name & " kept the survey join.")
    of joNothing:
      state.log.add(sevWarning, j.name, j.name & " dropped the survey join: the survey " &
        "matches none of its traces.")
      words.setLen 0 # the plan's "keys changed" was not applied; the line says it
    of joFailed, joCancelled:
      # One sentence, not the words again (they would say the same thing).
      let why = if j.outcome == joCancelled: "the match was cancelled."
                elif words.len > 0: "the match failed: " & words[0] & "."
                else: "the match failed."
      state.log.add(sevWarning, j.name, j.name & " dropped the survey join: " & why)
      words.setLen 0
    of joMapOnly, joNone: discard
  # Placing lines, once a file, after the summary so it does not say them twice.
  if j.outcome in {joJoined, joNothing} and not j.carried:
    for c in j.survey.coords:
      for (severity, text) in coordWords(c.report, c.name):
        state.log.add(severity, c.name, text)
        words.add text
  state.joinReport = JoinReport(serial: state.joinReport.serial + 1, session: j.session,
    name: j.name, outcome: j.outcome, words: words, unmatched: unmatched, heldAtJoin: j.held)
  var made = plan
  made.options = j.options
  state.joining = Joining()
  if made.sources.len > 0: state.makeO(made)

proc endJoin(state: var AppState; outcome: JoinOutcome; error = "") =
  ## The match ends: the panels it paused read their file again, and what it
  ## did, or why it did nothing, is kept for the import's end (once its files
  ## are on the map: `finishImport`). A file joined keeps what it was joined
  ## with (its records are checked against that survey) and has its
  ## positions read again from its keys. A cancelled or failed import takes
  ## off the map what it put there, and stops the loads it started.
  template j: untyped = state.joining
  state.resumeReaders()
  let i = state.findSession(j.session)
  var words: seq[string] = @[]
  case outcome
  of joJoined, joNothing:
    # The distances in the unit confirmed, else the survey files' or the file's.
    # (the grid unit only: an `if` that gives the geometry copies it, every
    # relation record of a large X file, on the UI thread)
    let unit = wordsUnit(j.units.survey, (if j.geometry.isNil: GridUnit()
      else: j.geometry.gridUnit), (if i >= 0: headerUnitOf(state.sessions[i].crs) else: suNotGiven))
    words = planWords(j.plan, j.survey, j.options, unit)
    if i >= 0:
      let s = state.sessions[i]
      let before = state.joinedOf(s.id)
      if before >= 0: state.joins.delete(before)
      if outcome == joJoined:
        if j.joined: s.setKeysRevision(j.revision) # before the jobs below read the keys
        state.joins.add Joined(session: s.id, files: j.files, options: j.options,
          units: j.units, plan: j.plan, survey: j.survey, words: words, geometry: j.geometry,
          relations: j.relations)
        if j.plan.changes > 0 or j.movesTouched: state.readPositions(s) # the map's, from the keys
        if j.movesCount > 0:
          state.log.add(sevInfo, s.name, "Station moves applied to " & plural(j.movesCount,
              "trace") &
            " of " & s.name & ".")
        state.checkRecords(s)
      if j.survey.notes.len > 0:
        state.log.add(sevInfo, s.name, "The survey files' headers say: " &
          j.survey.notes.join("; ") & ".")
  of joCancelled:
    if not j.carried:
      words = @["The survey import was cancelled: " & j.name & " is as it was, and so is the map."]
  of joFailed:
    if j.carried: words = @[error] # the drop line names it; not shown as the words too
    else:
      words = @["The survey import failed: " & error & ". " & j.name & " is as it was, and " &
        "so is the map."]
  of joNone, joMapOnly: discard
  (j.job, j.outcome, j.words, j.waits) = (NoJob, outcome, words, true)
  if outcome in {joCancelled, joFailed}:
    for job in j.loads:
      discard state.jobs.cancel(job)
      state.droppedLoads.add job
    # its layers taken off, those they replaced put back as they were
    let wasKey = state.checkKey
    for n in countdown(j.added.high, 0): # the last put back first: it may have replaced one added
      let id = j.added[n]
      var back = -1
      for k in 0 ..< j.replaced.len:
        if j.replaced[k].by == id: back = k
      if back >= 0:
        let skipped = state.survey.putBack(id, move j.replaced[back].layers)
        for l in skipped: # one loaded since holds its kind
          let by = state.survey.clashIndex(l)
          state.log.add(sevWarning, l.name, l.name & " is not put back: " &
            (if by >= 0: state.survey.layers[by].name else: "a file") & ", loaded since, " &
            "holds its " & kindsText(l.contents) & " records.")
      else: discard state.survey.remove(id)
    state.pruneDerived()
    if j.added.len > 0:
      state.followMap()
      if state.checkLayer >= 0 and state.checkKey != wasKey:
        for s in state.sessions: # against the relation file the map has again
          if s.id == j.session: j.checkLater = true # (below)
          elif state.joinedRelations(s.id) < 0: state.checkRecords(s)
    j.loads.setLen 0
  # A relation file loaded while it ran: checked against now, once (a file
  # joined was checked above).
  if j.checkLater and outcome != joJoined and i >= 0 and
      state.joinedRelations(state.sessions[i].id) < 0:
    state.checkRecords(state.sessions[i])
  j.checkLater = false
  if j.loads.len == 0: state.finishImport()

proc loaded(state: var AppState; job: JobId; layer: SurveyLayerId) =
  ## A load the import under way started is over (`layer` its layer;
  ## `NoSurveyLayer` when it failed): the import ends when it was the last.
  template j: untyped = state.joining
  let at = j.loads.find(job)
  if at >= 0:
    j.loads.delete(at)
    if layer != NoSurveyLayer: j.added.add layer
    if j.loads.len == 0 and j.waits: state.finishImport()
  elif job != NoJob and job == j.job and layer != NoSurveyLayer:
    j.added.add layer # a layer the import's read made (taken out again at a cancel)

proc moveBasesOf(state: AppState; id: SessionId): seq[ReceiverBase] =
  ## The receiver fields a station move replaced in open file `id`; empty when none.
  for b in state.moveBases:
    if b.session == id: return b.bases

proc putMoveBases(state: var AppState; id: SessionId; bases: seq[ReceiverBase]) =
  ## Remembers `bases` for open file `id`. Empty forgets them.
  var i = 0
  while i < state.moveBases.len:
    if state.moveBases[i].session == id:
      if bases.len == 0: state.moveBases.delete(i)
      else: state.moveBases[i].bases = bases
      return
    inc i
  if bases.len > 0: state.moveBases.add (session: id, bases: bases)

proc dropMoveBases(state: var AppState; id: SessionId) =
  ## Forgets the receiver fields remembered for open file `id`.
  state.moveBases.keepItIf(it.session != id)

proc enqueueMoves(state: var AppState; id: SessionId) =
  ## Has open file `id` take the project's station moves, once no join runs.
  if id notin state.moveQueue: state.moveQueue.add id

proc drainProjectMoves(state: var AppState) =
  ## The project's survey will not be matched. Every file waiting for that
  ## join takes the station moves on its own.
  for id in state.project.queue: state.enqueueMoves(id)
  state.project.queue.setLen 0

proc takeJoinPlan(state: var AppState; m: sink Msg) =
  ## The survey files read and what joining them does: when it changes some
  ## trace's keys, the readers of the file let go of it and the join's second
  ## job (`joinApplyWork`, the file to itself) does it; else it ends here.
  template j: untyped = state.joining
  if m.job != j.job or j.step != jpReading or j.cleared: return # (a join no longer wanted)
  let i = state.findSession(m.planSession)
  if i < 0: return # closed meanwhile: the job's end says so
  if not m.geometry.isNil: j.geometry = move m.geometry # (a project's match keeps its own)
  j.relations = move m.relations
  if j.relations.isNil and m.reusedAt >= 0 and m.reusedAt < j.files.len:
    let l = state.survey.findFile(j.files[m.reusedAt].path)
    for r in j.reused: # (the one the read used, kept alive since)
      if l >= 0 and state.survey.layers[l].relations == r: j.relations = r
    if j.relations.isNil and j.reused.len == 1: j.relations = j.reused[0]
  j.plan = move m.plan
  j.survey = move m.joinSurvey
  # The units not chosen: what the headers say, as the import read them.
  j.units = j.units.resolved(j.survey.heads, headerUnitOf(state.sessions[i].crs))
  # Placed into a project system: the survey's unit is that system's, when it is a length.
  var placed = suNotGiven
  for c in j.survey.coords:
    if not c.report.noTarget and c.report.placedUnit in {suMetres, suFeet, suUsFeet}:
      placed = c.report.placedUnit
      break
  if placed in {suMetres, suFeet, suUsFeet} and j.units.survey != placed:
    j.units.survey = placed
    j.units.surveyFromHeaders = false
  # A carried rematch that matches no seismic trace is dropped, not applied:
  # filling stations the headers lack still counts as a key change, so
  # `changes` alone would keep a join that matched nothing.
  let noTrace = j.carried and j.plan.matched == 0
  let moves = state.stationMoves
  let bases = state.moveBasesOf(j.session)
  let needMoves = moves.len > 0 or bases.len > 0
  if noTrace:
    # A carried rematch that matches no trace is dropped. Moves still waiting
    # are applied on their own once the join has ended.
    state.endJoin(joNothing)
    if needMoves: state.enqueueMoves(j.session)
  elif j.plan.changes == 0 and not needMoves:
    # Nothing to change: the readers need not stop.
    let nothing = j.plan.found[prSource] + j.plan.found[prReceiver] == 0
    state.endJoin(if nothing: joNothing else: joJoined)
  else:
    let s = state.sessions[i]
    state.moveQueue.keepItIf(it != j.session)
    state.pauseReaders(s.path)
    let tableOnly = j.files.allIt(it.kind == jkCsv)
    let relations = if j.relations.isNil: nil else: addr j.relations[]
    j.job = state.jobs.submit(JobSpec(title: "Import the survey for " & s.name,
      lane: jlInteractive, exclusive: @[s.path]), joinApplyWork(s.filePtr, s.path, s.id,
      addr j.geometry[], j.plan.replace, tableOnly, state.jobs.holdRelease, state.inbox.poster,
      relations, moves, bases))
    j.step = jpJoining

proc takeJoined(state: var AppState; m: Msg) =
  ## The join's second job did it (its end, `onFinished`, ends the join).
  template j: untyped = state.joining
  if m.job == j.job and j.step == jpJoining and m.joinedSession == j.session:
    j.joined = true
    j.held = m.heldAtJoin
    j.revision = m.joinedRevision
    j.movesTouched = m.joinedMoves > 0
    j.movesCount = m.joinedMoves
    if state.findSession(m.joinedSession) >= 0:
      state.putMoveBases(m.joinedSession, m.joinedBases)
    if m.changed != j.plan.changes:
      state.log.add(sevWarning, j.name, "The import changed " & plural(m.changed, "trace") &
        " where " & $j.plan.changes & " were expected (parseSEG: " & $m.stats & ").")

proc takeMoves(state: var AppState; m: Msg) =
  ## A station-move job did it (its end, `finishMoves`, refreshes the map).
  if m.job != state.movesJob or m.movedSession != state.movesSession: return
  state.movesDone = true
  state.movesChanged = m.movedCount
  state.movesRevision = m.movedRevision
  if state.findSession(m.movedSession) >= 0:
    state.putMoveBases(m.movedSession, m.movedBases)

proc takeLeap(state: var AppState; m: Msg) =
  ## A leap-second re-read did it (its end, `finishLeap`, publishes the revision).
  if m.job != state.leapJob or m.leapSession != state.leapSession: return
  state.leapDone = true
  state.leapChanged = m.leapChanged
  state.leapRevision = m.leapRevision

proc selectUnmatched(state: var AppState; cmd: Command) =
  ## `ckSelectUnmatched`: the traces of a joined file the survey has no
  ## source or receiver for become the selection; the main panel shows the
  ## record of the first when it shows the file and none of them is on show.
  let j = state.joinedOf(cmd.unmatchedOf)
  let i = state.findSession(cmd.unmatchedOf)
  if j < 0 or i < 0:
    state.ignore(cmd, $cmd.unmatchedOf & " has no survey imported")
    return
  let s = state.sessions[i]
  var ids = newSeqOfCap[int](state.joins[j].plan.unmatched.len)
  for t in state.joins[j].plan.unmatched: ids.add s.base + t
  state.selection.select(ids, smReplace)
  let k = state.findPanel(MainPanel)
  let (shown, gather) = state.shownTraces(k)
  var onShow = 0
  if shown == i:
    for t in state.joins[j].plan.unmatched:
      if t in gather: inc onShow
  state.log.add(sevInfo, s.name, (if ids.len == 0: "No trace of " & s.name &
    " is unmatched." else: plural(ids.len, "unmatched trace") & " of " & s.name &
    " selected" & (if shown == i: ", " & $onShow & " in the record shown." else: ".")))
  if shown == i and onShow == 0 and ids.len > 0:
    let g = s.gatherOf(state.joins[j].plan.unmatched[0])
    if g >= 0: state.show(MainPanel, s.id, g)

# --------------------------------------------------------------- project --
# A project (docs/project.md): the store's home, the survey kept and every
# file opened matched to it, the presets, the filters and the windows' own
# arrangement. Its jobs are `core/projectjobs`.

proc startListing(state: var AppState; paths: seq[string]; title, folder: string;
    by: CommandOrigin)

proc keepSurvey(state: var AppState; files: seq[JoinFile]; resume: seq[ImportFile] = @[];
  before: seq[SurveyCopy] = @[])

proc projectChanged(state: var AppState) =
  ## The project's document changed: written `SaveDelay` later. A survey file the project
  ## named that no layer uses (another of its kind was loaded in its place) is dropped from
  ## it now.
  template p: untyped = state.project
  if p.unused.len > 0 and not p.readOnly:
    let before = p.doc.survey
    var kept: seq[SurveyCopy] = @[]
    var looks: seq[OriginalLook] = @[]
    for n, c in p.doc.survey:
      if c.copy notin p.unused:
        kept.add c
        if n < p.originals.len: looks.add p.originals[n]
    p.doc.survey = kept
    p.originals = looks
    p.unused.setLen 0
    # the survey store is written again from the copies that stay
    var files: seq[JoinFile] = @[]
    for c in kept: files.add JoinFile(path: p.dir.partOf(c.copy), kind: c.kind, role: c.role)
    if files.len > 0 and p.survey == srLoaded:
      state.keepSurvey(files, before = before)
  inc state.project.docRev
  inc state.project.revision
  state.project.changedAt = getMonoTime()

proc lastFolderText(p: ProjectState; folder: string): string =
  ## `folder` as the project keeps its last folder: "N|rest", under the found data folder
  ## N; "" when it lies under none (a string check, no file system).
  for i, f in p.folders:
    if f.state == psFound and f.path.len > 0:
      if folder == f.path: return $i & "|"
      if folder.startsWith(f.path & DirSep): return $i & "|" & folder[f.path.len + 1 .. ^1]

proc lastFolderStart(p: ProjectState; first: string): string =
  ## The folder a project opens listing: its last one when it lies under a data folder that
  ## was found, else `first`, the first data folder found.
  result = first
  let at = p.doc.lastFolder.find('|')
  if at > 0:
    try:
      let i = parseInt(p.doc.lastFolder[0 ..< at])
      if i in 0 ..< p.folders.len and p.folders[i].state == psFound:
        let rest = p.doc.lastFolder[at + 1 .. ^1]
        result = if rest.len == 0: p.folders[i].path else: p.folders[i].path / rest
    except ValueError:
      discard

proc forgetFileMemory(state: var AppState) =
  ## What is remembered about the files opened this run, handed to the store thread and
  ## waited for (`handOverRecords`, at most `HandOverWait`; what is not confirmed written is
  ## said), then forgotten here: the files of the next project are looked up again.
  state.sayUnwritten(state.handOverRecords(HandOverWait), "before the project changed",
    stderrToo = false)
  state.edits.clear()
  state.editKey.clear()
  inc state.editsMoved
  state.remembered.clear()
  state.bound.clear()
  state.parked.clear()

const
  ReadOnlyShotLog* = "The project is open read-only: the shot log is not saved."
  ShotLogNotStored* = "The shot log is not stored: no project is open."
  ShotLogEditsDropped* = "The column count changed: the edited cells were dropped."
  ShotLogLineBreak* = "The cell was not changed: it cannot hold a line break."
  ColumnsAsLast* = "Columns set as in the last shot log."

proc findShot(state: AppState; id: int): int =
  result = -1
  for i, s in state.shotLogs:
    if s.id == id: return i

func shotLayerFile(state: AppState; loaded: LoadedShotLog): string =
  ## The file a shot-log layer is named by: the project's copy, from the moment the
  ## project holds one, else the file it was read from (the book does not keep that).
  if state.inProject and loaded.stored.len > 0:
    result = state.project.dir.partOf(loaded.stored.shotLogCopy)
  elif loaded.source.len > 0: result = loaded.source
  else: result = loaded.name

proc moveMapChoice(state: var AppState; kind: MapLayerKind; fromPath, toPath: string) =
  ## A layer renamed from `fromPath` to `toPath` keeps the size and tick set under the
  ## old name, and the old name is left untouched. One name per layer.
  if fromPath.len == 0 or fromPath == toPath: return
  for role in PointRole:
    let oldKey = MapLayerKey(kind: kind, path: fromPath, role: role)
    let newKey = MapLayerKey(kind: kind, path: toPath, role: role)
    let scale = state.map.scaleOf(oldKey)
    let on = state.map.shown(oldKey)
    if scale != 1'f32 or not on:
      if state.map.shown(newKey) != on: state.map.show(newKey, on)
      if state.map.scaleOf(newKey) != scale and validScale(scale):
        state.map.setScale(newKey, scale)
    if not state.map.shown(oldKey): state.map.show(oldKey, true)
    if state.map.scaleOf(oldKey) != 1'f32: state.map.setScale(oldKey, 1)

proc setShotLayer(state: var AppState; loaded: LoadedShotLog; layer: ref SurveyLayer) =
  ## Puts the map layer a job made of loaded shot log `loaded` in the survey, in place
  ## of the one before; none (`layer` nil) takes the old one off. Named by the file the
  ## project holds, from the moment it holds one.
  let at = state.survey.findShotLog(loaded.id)
  if layer == nil:
    if at >= 0: discard state.survey.remove(state.survey.layers[at].id)
  else:
    let file = state.shotLayerFile(loaded)
    var oldPath = ""
    if at >= 0: oldPath = state.survey.layers[at].path
    layer.shotLog = loaded.id
    layer.path = file
    layer.name = loaded.name
    discard state.survey.add(move layer[])
    if oldPath != file: state.moveMapChoice(mlShotLog, oldPath, file)
    state.adoptMapFile(loShotLog, file)

proc dropShotLayers(state: var AppState) =
  ## Takes every shot log's layer off the map.
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.len:
    if state.survey.layers[i].origin == loShotLog: ids.add state.survey.layers[i].id
  for id in ids: discard state.survey.remove(id)

proc dropShotLogs(state: var AppState) =
  ## Cancels a shot log's jobs and drops the loaded logs. A close, or a
  ## project opening, starts from none. A delete already asked for is left
  ## running: the document no longer names the copy, and cancelling it would
  ## leave the file.
  var kept: seq[ShotLogWork] = @[]
  for w in state.shotWork:
    if w.kind == sjDelete: kept.add w
    elif w.job != NoJob: discard state.jobs.cancel(w.job)
  state.shotWork = kept
  state.follow.dropAll()
  state.stopShotTraces()
  state.dropShotLayers()
  state.shotLogs.setLen 0
  inc state.shotLogsRev

proc takenShotFiles(state: AppState): seq[string] =
  for s in state.project.doc.shotLogs: result.add s.file
  for w in state.shotWork:
    if w.stored.len == 0: continue
    if w.kind == sjDelete and w.source != state.project.dir: continue
    result.add w.stored
  for s in state.shotLogs:
    if s.stored.len > 0: result.add s.stored

proc submitShotSave(state: var AppState; i: int) =
  let loaded = state.shotLogs[i]
  loaded.busy = true
  let sink = ShotLogSink()
  let path = state.project.dir.partOf(loaded.stored.shotLogCopy)
  let job = state.jobs.submit(saveSpec(path),
    saveShotLog(state.project.dir, loaded.stored, loaded.log, loaded.map, sink))
  state.shotWork.add ShotLogWork(job: job, kind: sjSave, id: loaded.id, sink: sink,
    name: loaded.name, source: loaded.source, stored: loaded.stored, map: loaded.map)

proc submitShotDelete(state: var AppState; stored: string; afterDocument = false) =
  ## Removes the project copy `stored` on a job. The name stays taken until
  ## that job ends, so a new copy is not written there first. With `afterDocument`, the job
  ## first waits for the disk thread to write what it holds (the project's document, which
  ## no longer names the copy), so a program that dies later never reopens on a missing copy.
  if stored.len == 0 or not state.inProject or state.readOnlyProject: return
  let path = state.project.dir.partOf(stored.shotLogCopy)
  let sink = ShotLogSink()
  let job = state.jobs.submit(removeSpec(path), removeShotLogCopy(path, sink,
    (if afterDocument: addr state.disk else: nil)))
  state.shotWork.add ShotLogWork(job: job, kind: sjDelete, id: -1, sink: sink,
    name: stored, source: state.project.dir, stored: stored)

proc submitShotRebuild(state: var AppState; i: int) =
  let loaded = state.shotLogs[i]
  loaded.busy = true
  let sink = ShotLogSink()
  let job = state.jobs.submit(remapSpec(loaded.source),
    rebuildShotLog(loaded.log, loaded.map, sink))
  state.shotWork.add ShotLogWork(job: job, kind: sjRebuild, id: loaded.id, sink: sink,
    name: loaded.name, source: loaded.source, stored: loaded.stored, map: loaded.map)

proc storeOrSay(state: var AppState; i: int) =
  ## Copies a loaded log into the project, or says why it is not stored.
  ## A file that already sits where the copy would be written is not that
  ## copy: its name is taken, so the copy is written beside it.
  let loaded = state.shotLogs[i]
  if not state.inProject:
    state.log.add(sevInfo, "shot log", ShotLogNotStored)
    return
  if state.readOnlyProject:
    state.log.add(sevWarning, "shot log", ReadOnlyShotLog)
    return
  var taken = state.takenShotFiles()
  var file = copyName(loaded.source.extractFilename, taken)
  if samePath(canonical(loaded.source), canonical(state.project.dir.partOf(file.shotLogCopy))):
    taken.add file
    file = copyName(loaded.source.extractFilename, taken)
  if not file.isShotLogFile:
    state.log.add(sevWarning, "shot log", file & " could not be saved.")
    return
  loaded.stored = file
  state.submitShotSave(i)

proc loadStoredShotLogs(state: var AppState) =
  ## Reads each shot log the open project stores, on a job.
  if not state.inProject: return
  for s in state.project.doc.shotLogs:
    let path = state.project.dir.partOf(s.file.shotLogCopy)
    let sink = ShotLogSink()
    let job = state.jobs.submit(loadSpec(path), loadShotLog(path, s.map, sink))
    state.shotWork.add ShotLogWork(job: job, kind: sjLoad, id: -1, sink: sink,
      name: s.name, source: path, stored: s.file, map: s.map)

proc importShotLogCmd(state: var AppState; cmd: Command) =
  if cmd.logPath.len == 0:
    state.ignore(cmd, "no file was named")
    return
  if cmd.logMapped:
    let fault = mapFault(cmd.logMap)
    if fault.len > 0:
      state.ignore(cmd, fault.strip(leading = false, chars = {'.'}))
      return
  let path = canonical(cmd.logPath)
  var name = path.extractFilename.splitFile.name
  if name.len == 0: name = path.extractFilename
  if name.len > MaxShotLogName: name.setLen(MaxShotLogName)
  var remembered = ShotLogMap()
  var headers: seq[string] = @[]
  var remember = false
  if not cmd.logMapped and state.inProject and state.project.doc.lastShotMap.isSome:
    let kept = state.project.doc.lastShotMap.get
    remembered = kept.map
    headers = kept.headers
    remember = true
  let sink = ShotLogSink()
  let job = state.jobs.submit(importSpec(path),
    importShotLog(path, cmd.logMap, cmd.logMapped, sink, remembered, remember, headers))
  state.shotWork.add ShotLogWork(job: job, kind: sjImport, id: -1, sink: sink,
    name: name, source: path, map: cmd.logMap)

func storedRemovedLine(files: seq[string]): string =
  ## What Messages says after the project's own stored shot-log copies were removed: each
  ## file's name inside the project (`files` are the plain names under `shotlogs/`), that it was the project's own copy, and that the file
  ## it was first imported from was not opened or changed.
  "The project's own cop" & (if files.len == 1: "y " else: "ies ") & files.mapIt("shotlogs/" &
      it).join(", ") &
    (if files.len == 1: " was" else: " were") & " removed. The file" &
    (if files.len == 1: " it was" else: "s they were") &
    " first imported from " & (if files.len == 1: "was" else: "were") &
    " not opened or changed."

proc submitShotStoreDelete(state: var AppState; key: string)

proc removeShotLogCmd(state: var AppState; cmd: Command) =
  if cmd.logIndex < 0 or cmd.logIndex >= state.shotLogs.len:
    state.ignore(cmd, "no such shot log")
    return
  if state.refuseBelowKeep(cmd): return
  let loaded = state.shotLogs[cmd.logIndex]
  let stored = loaded.stored
  let id = loaded.id
  var kept: seq[ShotLogWork] = @[]
  for w in state.shotWork:
    if w.id == id and state.jobs.cancel(w.job): discard
    else: kept.add w
  state.shotWork = kept
  state.follow.drop(id)
  if state.stKey.log == id: state.stopShotTraces()
  state.setShotLayer(loaded, nil)
  state.shotLogs.delete(cmd.logIndex)
  inc state.shotLogsRev
  if stored.len == 0 or not state.inProject: return
  if state.readOnlyProject:
    state.log.add(sevWarning, "shot log", ReadOnlyShotLog)
    return
  var left: seq[StoredShotLog] = @[]
  for s in state.project.doc.shotLogs:
    if s.file != stored: left.add s
  state.project.doc.shotLogs = left
  state.projectChanged()
  state.submitShotDelete(stored)
  state.submitShotStoreDelete(stored)
  state.log.add(sevInfo, "shot log", storedRemovedLine(@[stored]))

proc clearShotLogCmd(state: var AppState; cmd: Command) =
  ## `ckClearShotLog`: every shot log is taken away wherever it is held: the loaded ones
  ## (rows, map layer, follow and shot-trace selection), a read or a save under way (cancelled,
  ## nothing of it applied later), and a writable project's copies (the document and, on a job,
  ## the files). A log's stored copy in the project is deleted with it, and Messages names
  ## each; the files the logs were first imported from are never opened or changed.
  let held = state.shotLogs.len
  var reading = false
  for w in state.shotWork:
    if w.kind in {sjImport, sjLoad, sjRemap, sjRebuild}: reading = true
  var copies: seq[string] = @[] # the project's copies, and those a save under way is writing
  if state.inProject:
    for s in state.project.doc.shotLogs: copies.add s.file
    for w in state.shotWork:
      if w.kind == sjSave and w.stored.len > 0 and w.stored notin copies: copies.add w.stored
  let stored = copies
  if held == 0 and not reading and stored.len == 0:
    state.ignore(cmd, "no shot log is loaded")
  elif stored.len > 0 and state.readOnlyProject:
    state.ignore(cmd, "the project is open read-only (" & state.project.whyReadOnly &
      "), and it keeps the shot log")
  elif state.refuseBelowKeep(cmd): discard
  else:
    state.dropShotLogs()
    if stored.len > 0:
      state.project.doc.shotLogs = @[]
      state.projectChanged()
      state.saveProject(first = true) # now, not `SaveDelay` later: the copies go next
      for file in stored:
        state.submitShotDelete(file, afterDocument = true)
        state.submitShotStoreDelete(file)
    state.log.add(sevInfo, "shot log", "The shot log" & (if held == 1: " was" else: "s were") &
      " cleared" & (if held > 1: " (" & $held & " logs)" else: "") &
      (if stored.len > 0: "; the project " & state.project.doc.name & " keeps none now" else: "") &
      ". " & (if stored.len > 0: storedRemovedLine(stored)
        else: "The files they were read from are not touched."))

proc remapShotLogCmd(state: var AppState; cmd: Command) =
  if cmd.logIndex < 0 or cmd.logIndex >= state.shotLogs.len:
    state.ignore(cmd, "no such shot log")
    return
  let loaded = state.shotLogs[cmd.logIndex]
  if loaded.busy:
    state.ignore(cmd, "the shot log is still being read")
    return
  if loaded.log == nil:
    state.ignore(cmd, "the shot log is not loaded")
    return
  if state.refuseBelowKeep(cmd): return
  let fault = mapFault(cmd.logMap)
  if fault.len > 0:
    state.ignore(cmd, fault.strip(leading = false, chars = {'.'}))
    return
  loaded.undo.setLen 0
  loaded.redo.setLen 0
  loaded.busy = true
  let sink = ShotLogSink()
  let job = state.jobs.submit(remapSpec(loaded.source),
    remapShotLog(loaded.log, cmd.logMap, sink))
  state.shotWork.add ShotLogWork(job: job, kind: sjRemap, id: loaded.id, sink: sink,
    name: loaded.name, source: loaded.source, stored: loaded.stored, map: cmd.logMap)

const ShotEditCap = 1000

proc shotLayoutCmd(state: var AppState; cmd: Command) =
  ## Keeps a grid layout: with the log in a writable project, and as the settings' last
  ## layout for the log's headers (a log read again, or one that is not stored, gets it).
  if cmd.slogIndex < 0 or cmd.slogIndex >= state.shotLogs.len:
    state.ignore(cmd, "no such shot log")
    return
  let loaded = state.shotLogs[cmd.slogIndex]
  if loaded.log == nil:
    state.ignore(cmd, "the shot log is not loaded")
    return
  if state.refuseLook(cmd): return
  var layout = cmd.slogLayout
  # the widths readLayout accepts: 0 to 1000 font sizes (NaN fails the test: 0)
  for c in layout.columns.mitems:
    if not (c.width >= 0 and c.width < 1000): c.width = 0
  if layout.columns.len > MaxLayoutColumns: layout.columns.setLen MaxLayoutColumns
  if layout.sort.len > MaxLayoutSort: layout.sort.setLen MaxLayoutSort
  let storing = cmd.origin == coWindow or state.agentLevel >= alKeep
  if not storing:
    if not loaded.layoutSplit:
      loaded.layoutKept = loaded.layout
      loaded.layoutSplit = true
    loaded.layout = layout
    state.notKept = true
    state.log.add(sevInfo, "shot log", "The grid layout is for this run only.")
    return
  if loaded.layoutSplit: loaded.layoutSplit = false
  loaded.layout = layout
  let key = headerKey(state.shotLogKeys(cmd.slogIndex))
  state.change(cmd.origin, s): s.shotLayouts.remember(key, layout)
  if loaded.stored.len > 0 and state.inProject and not state.readOnlyProject:
    var differs = false
    for s in state.project.doc.shotLogs.mitems:
      if s.file == loaded.stored and s.layout != layout:
        s.layout = layout
        differs = true
    if differs: state.projectChanged()

proc finishShotCell(state: var AppState; index: int) =
  let loaded = state.shotLogs[index]
  if loaded.stored.len > 0 and state.inProject and state.readOnlyProject:
    state.log.add(sevWarning, "shot log", ReadOnlyShotLog)
    state.submitShotRebuild(index)
  elif loaded.stored.len > 0 and state.inProject:
    state.submitShotSave(index)
  else:
    state.submitShotRebuild(index)

proc noteShotEdit(loaded: LoadedShotLog; row, col: int; before, after: string) =
  loaded.redo.setLen 0
  if before == after: return
  if loaded.undo.len >= ShotEditCap: loaded.undo.delete(0)
  loaded.undo.add ShotCellEdit(row: row, col: col, before: before, after: after)

proc shotLogReady(state: var AppState; cmd: Command): bool =
  if cmd.logIndex < 0 or cmd.logIndex >= state.shotLogs.len:
    state.ignore(cmd, "no such shot log")
    return false
  let loaded = state.shotLogs[cmd.logIndex]
  if loaded.busy:
    state.ignore(cmd, "the shot log is still being read")
    return false
  if loaded.log == nil:
    state.ignore(cmd, "the shot log is not loaded")
    return false
  true

proc editShotCellCmd(state: var AppState; cmd: Command) =
  if not state.shotLogReady(cmd): return
  if state.refuseBelowKeep(cmd): return
  let loaded = state.shotLogs[cmd.logIndex]
  let before = loaded.log.cell(cmd.logRow, cmd.logCol)
  if not loaded.log.setCell(cmd.logRow, cmd.logCol, cmd.logCell):
    state.log.add(sevWarning, "shot log", ShotLogLineBreak)
    return
  loaded.noteShotEdit(cmd.logRow, cmd.logCol, before, cmd.logCell)
  state.finishShotCell(cmd.logIndex)

proc undoShotEditCmd(state: var AppState; cmd: Command) =
  if not state.shotLogReady(cmd): return
  if state.refuseBelowKeep(cmd): return
  let loaded = state.shotLogs[cmd.logIndex]
  if loaded.undo.len == 0: return
  let step = loaded.undo[^1]
  if not loaded.log.setCell(step.row, step.col, step.before):
    state.log.add(sevWarning, "shot log", ShotLogLineBreak)
    return
  loaded.undo.setLen(loaded.undo.len - 1)
  if loaded.redo.len >= ShotEditCap: loaded.redo.delete(0)
  loaded.redo.add step
  state.finishShotCell(cmd.logIndex)

proc redoShotEditCmd(state: var AppState; cmd: Command) =
  if not state.shotLogReady(cmd): return
  if state.refuseBelowKeep(cmd): return
  let loaded = state.shotLogs[cmd.logIndex]
  if loaded.redo.len == 0: return
  let step = loaded.redo[^1]
  if not loaded.log.setCell(step.row, step.col, step.after):
    state.log.add(sevWarning, "shot log", ShotLogLineBreak)
    return
  loaded.redo.setLen(loaded.redo.len - 1)
  if loaded.undo.len >= ShotEditCap: loaded.undo.delete(0)
  loaded.undo.add step
  state.finishShotCell(cmd.logIndex)

proc headerTooLong(log: ShotLog): bool =
  ## Whether any header name is longer than a shot log's name. `columnName`
  ## has already trimmed the ends.
  if log == nil: return false
  for col in 0 ..< log.width:
    if log.columnName(col).len > MaxShotLogName: return true
  false

proc headerNamesOf(log: ShotLog; map: ShotLogMap): seq[string] =
  ## Header names of `log`, as `columnName` returns them. Empty when `map`
  ## has no header. A name longer than a shot log's name is not stored: the
  ## caller does not remember that file.
  result = @[]
  if log == nil or not map.hasHeader: return
  let n = min(log.width, MaxShotLogColumns)
  for col in 0 ..< n:
    result.add log.columnName(col)

proc settleShotMap(state: var AppState; log: ShotLog; map: ShotLogMap) =
  ## Remembers the column map a shot log ended with. A read-only project, or
  ## none, remembers nothing. A file with a header name longer than a shot
  ## log's name, after trimming, is not remembered. Removing a log does not
  ## call this.
  if not state.inProject or state.readOnlyProject: return
  if log.headerTooLong: return
  var kept = LastShotMap()
  if state.project.doc.lastShotMap.isSome:
    kept = state.project.doc.lastShotMap.get
  state.project.doc.lastShotMap = some(LastShotMap(map: map,
    headers: headerNamesOf(log, map), mapLater: kept.mapLater, later: kept.later))
  state.projectChanged()

proc tookShotImport(state: var AppState; w: ShotLogWork) =
  let r = w.sink.result
  let loaded = LoadedShotLog(id: state.nextShotId, name: w.name, source: w.source,
    map: r.map, log: r.log, view: r.view, revision: 1)
  var names: seq[string] = @[]
  for c in 0 ..< r.log.width: names.add columnKey(r.log.columnName(c), c)
  loaded.layout = state.settings.shotLayouts.layoutFor(headerKey(names))
  inc state.nextShotId
  state.shotLogs.add loaded
  state.follow.keep(loaded.id, r.index)
  state.storeOrSay(state.shotLogs.high)
  state.setShotLayer(loaded, r.layer)
  inc state.shotLogsRev
  state.settleShotMap(r.log, r.map)
  if r.usedLast: state.log.add(sevInfo, "shot log", ColumnsAsLast)

proc submitShotStore(state: var AppState; loaded: LoadedShotLog)

proc tookShotLoad(state: var AppState; w: ShotLogWork) =
  if not state.inProject: return
  let r = w.sink.result
  let loaded = LoadedShotLog(id: state.nextShotId, name: w.name, source: w.source,
    stored: w.stored, map: r.map, log: r.log, view: r.view, revision: 1)
  for s in state.project.doc.shotLogs:
    if s.file == w.stored: loaded.layout = s.layout
  if loaded.layout.isDefault:
    # a project saved before layouts existed: the settings' layout for these headers
    var names: seq[string] = @[]
    for c in 0 ..< r.log.width: names.add columnKey(r.log.columnName(c), c)
    loaded.layout = state.settings.shotLayouts.layoutFor(headerKey(names))
  inc state.nextShotId
  state.shotLogs.add loaded
  state.follow.keep(loaded.id, r.index)
  state.setShotLayer(loaded, r.layer)
  inc state.shotLogsRev
  state.submitShotStore(loaded)

func recordsWanted(state: AppState): string

proc dropEndedStores(state: var AppState) =
  var live: seq[JobId] = @[]
  for id in state.shotStoreJobs:
    let info = state.jobs.info(id)
    if info.isSome and info.get.state in {jsQueued, jsRunning}: live.add id
  state.shotStoreJobs = live

proc cancelShotStores(state: var AppState) =
  ## Stops every shot-log store or drop still listed, before the project is forgotten.
  ## One already past its cancel check still asks the store captured at submit.
  for id in state.shotStoreJobs: discard state.jobs.cancel(id)
  state.shotStoreJobs.setLen(0)

proc cancelSurveyDb(state: var AppState) =
  ## Stops every survey fill or clear still listed, before the project is forgotten
  ## or another fill or clear is submitted. One already past its cancel check still
  ## asks the store captured at submit.
  for id in state.surveyDbJobs: discard state.jobs.cancel(id)
  state.surveyDbJobs.setLen(0)

proc submitShotStore(state: var AppState; loaded: LoadedShotLog) =
  ## One background replace of `loaded` into the project records database, from
  ## the view in memory. Nothing is submitted when that database is not the one
  ## open, or when the project is not a writable one with an id.
  if loaded.stored.len == 0: return
  if not state.inProject or state.readOnlyProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  let width = if loaded.log == nil: 0 else: loaded.log.width
  let headers = columnNames(loaded.log, loaded.map, width)
  let geo = if state.project.geometry.isNil: nil else: addr state.project.geometry[]
  state.dropEndedStores()
  let id = state.jobs.submit(storeShotLogSpec(loaded.name, state.recordsPath),
    storeShotLogWork(loaded.stored, loaded.view, loaded.map, headers, access,
      state.inbox.poster, geo))
  if geo != nil: state.holdGeometry(id, state.project.geometry)
  state.shotStoreJobs.add id

proc submitShotStoreDelete(state: var AppState; key: string) =
  ## One background delete of the job rows stored under `key`. Nothing is
  ## submitted when `key` was never stored, or when the project database is
  ## not the one open, or when the project is not a writable one with an id.
  if key.len == 0: return
  if not state.inProject or state.readOnlyProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  state.dropEndedStores()
  let id = state.jobs.submit(deleteShotLogSpec(key, state.recordsPath),
    deleteShotLogWork(key, access, state.inbox.poster))
  state.shotStoreJobs.add id

proc submitSurveyFill(state: var AppState; oGeo: ref SurveyGeometry = nil) =
  ## One background replace of the survey in memory into the job tables. Nothing
  ## is submitted when that database is not the one open, when the project is not
  ## a writable one with an id, or when no geometry is loaded. `oGeo` is the made
  ## O file's geometry when that is loaded apart from the joined one. A fill or
  ## clear still listed is cancelled first, so a later one is the one that writes.
  if state.project.geometry.isNil: return
  if not state.inProject or state.readOnlyProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  let oPtr = if oGeo.isNil: nil else: addr oGeo[]
  state.cancelSurveyDb()
  let id = state.jobs.submit(fillSurveySpec(state.recordsPath),
    fillSurveyWork(access, addr state.project.geometry[], oPtr, state.inbox.poster))
  state.holdGeometry(id, state.project.geometry)
  if not oGeo.isNil: state.holdGeometry(id, oGeo)
  state.surveyDbJobs.add id

proc adoptSurveyGeometry(state: var AppState; geo: ref SurveyGeometry;
    survey: JoinSurvey) =
  ## The project's survey geometry is now `geo`. A writable project fills the
  ## receiver rows from it here, so every assignment submits the fill once.
  state.project.geometry = geo
  state.project.joinSurvey = survey
  state.submitSurveyFill()

proc submitSurveyClear(state: var AppState) =
  ## One background clear of the survey's job rows. Nothing is submitted when the
  ## project database is not the one open, or when the project is not a writable
  ## one with an id. A fill still listed is cancelled first, so it cannot refill.
  if not state.inProject or state.readOnlyProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  state.cancelSurveyDb()
  let id = state.jobs.submit(surveyClearSpec(state.recordsPath),
    surveyClearWork(access, state.inbox.poster))
  state.surveyDbJobs.add id

proc tookShotSave(state: var AppState; w: ShotLogWork) =
  let i = state.findShot(w.id)
  if i < 0:
    state.submitShotDelete(w.stored)
    return
  let loaded = state.shotLogs[i]
  loaded.busy = false
  if w.sink.result.ok:
    state.follow.keep(loaded.id, w.sink.result.index)
    state.setShotLayer(loaded, w.sink.result.layer)
    loaded.view = w.sink.result.view
    inc loaded.revision
    inc state.shotLogsRev
  if not state.inProject or state.readOnlyProject: return
  var found = false
  for s in state.project.doc.shotLogs.mitems:
    if s.file == w.stored:
      s.map = w.map
      s.name = w.name
      found = true
  if not found:
    state.project.doc.shotLogs.add StoredShotLog(name: w.name, file: w.stored, map: w.map,
      layout: loaded.layout)
  state.projectChanged()
  if w.sink.result.ok: state.submitShotStore(loaded)

proc tookShotRemap(state: var AppState; w: ShotLogWork) =
  let i = state.findShot(w.id)
  if i < 0: return
  let loaded = state.shotLogs[i]
  loaded.busy = false
  let r = w.sink.result
  state.follow.keep(loaded.id, r.index)
  state.setShotLayer(loaded, r.layer)
  loaded.log = r.log
  loaded.view = r.view
  loaded.map = r.map
  inc loaded.revision
  inc state.shotLogsRev
  state.settleShotMap(r.log, r.map)
  if r.dropped: state.log.add(sevWarning, "shot log", ShotLogEditsDropped)
  if loaded.stored.len == 0 or not state.inProject: return
  if state.readOnlyProject:
    state.log.add(sevWarning, "shot log", ReadOnlyShotLog)
  else:
    state.submitShotSave(i)

proc tookShotRebuild(state: var AppState; w: ShotLogWork) =
  let i = state.findShot(w.id)
  if i < 0: return
  let loaded = state.shotLogs[i]
  loaded.busy = false
  if w.sink.result.ok:
    state.follow.keep(loaded.id, w.sink.result.index)
    state.setShotLayer(loaded, w.sink.result.layer)
    loaded.view = w.sink.result.view
    inc loaded.revision
    inc state.shotLogsRev

proc takeShotLog(state: var AppState; job: JobInfo): bool =
  ## A shot log's job ended. The sink is read only here, after the job ended.
  ## A cancel leaves it unread. True when `job` was one.
  var at = -1
  for i, w in state.shotWork:
    if w.job == job.id: at = i
  if at < 0: return false
  result = true
  let w = state.shotWork[at]
  state.shotWork.delete(at)
  if job.state == jsCancelled:
    let i = state.findShot(w.id)
    if i >= 0: state.shotLogs[i].busy = false
    return
  if job.state != jsDone or w.sink == nil or not w.sink.result.ok:
    let i = state.findShot(w.id)
    if i >= 0: state.shotLogs[i].busy = false
    let why = if w.sink != nil and w.sink.result.reason.len > 0: w.sink.result.reason
              elif job.error.len > 0: job.error else: "The shot log could not be read."
    state.log.add(sevError, "shot log", if why.endsWith('.'): why else: why & ".")
    return
  case w.kind
  of sjImport: state.tookShotImport(w)
  of sjLoad: state.tookShotLoad(w)
  of sjSave: state.tookShotSave(w)
  of sjRemap: state.tookShotRemap(w)
  of sjRebuild: state.tookShotRebuild(w)
  of sjDelete: discard

proc dropAutoO(state: var AppState) =
  ## The O file being made, loaded or waiting to be kept is not wanted any more (a new import
  ## plans its own, the survey is cleared, the project closes): its job is cancelled and its end
  ## says nothing, its load is cancelled and undone.
  if state.autoJob != NoJob:
    discard state.jobs.cancel(state.autoJob)
    state.autoJob = NoJob
    state.autoSink = nil # (the job holds it until it ends)
    state.autoPlan = AutoOPlan()
  if state.autoAwaits.len > 0:
    for x in state.loading:
      if x.path == state.autoAwaits:
        discard state.jobs.cancel(x.job)
        state.droppedLoads.add x.job
  state.autoAwaits = ""
  state.madeWaits = ""
  state.autoFor.setLen 0

proc clearSession(state: var AppState) =
  ## Every open file closed, the survey files taken off the map, an import
  ## under way cancelled: a project begins, or ends, with nothing of before.
  state.dropShotLogs()
  if state.joining.job != NoJob: discard state.jobs.cancel(state.joining.job)
  if state.movesJob != NoJob: discard state.jobs.cancel(state.movesJob)
  if state.leapJob != NoJob: discard state.jobs.cancel(state.leapJob)
  if state.cutJob != NoJob: discard state.jobs.cancel(state.cutJob)
  if state.spsJob != NoJob: discard state.jobs.cancel(state.spsJob)
  state.dropAutoO()
  if state.recJob != NoJob: discard state.jobs.cancel(state.recJob)
  state.recJob = NoJob
  state.stopShotTraces()
  state.recHave = false
  state.recWhy = ""
  if state.vfJob != NoJob: discard state.jobs.cancel(state.vfJob)
  state.vfJob = NoJob
  state.vfLists.setLen 0
  state.moveQueue.setLen 0
  state.leapQueue.setLen 0
  state.moveBases.setLen 0
  for x in state.loading:
    if x.session == NoSession:
      discard state.jobs.cancel(x.job)
      state.droppedLoads.add x.job
  for o in state.opening.mitems: o.unwanted = true
  while state.sessions.len > 0: state.closeSession(state.sessions.high, quiet = true)
  state.dropUnderlays()
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.len:
    if state.survey.layers[i].origin == loSurveyFile: ids.add state.survey.layers[i].id
  for id in ids: discard state.survey.remove(id)
  state.followMap()

proc releaseLock(state: var AppState) =
  ## Lets the project's lock go, on a job (a close on a share may wait).
  if state.project.lock.locked:
    discard state.jobs.submit(JobSpec(title: "Let the project go", lane: jlInteractive,
      cancellable: false), unlockWork(stageRelease(state.project.dir, state.project.lock)))
    state.project.lock = FileLock()

proc voidCrsAsks(state: var AppState) =
  ## The run's system dropped and every look-up of the project's system still to be answered
  ## made stale (a project opens or closes, or the system is taken away).
  state.runCrs = none(CrsDef)
  inc state.crsSerial
  state.crsProjectAsk = state.crsSerial

func recordsWanted(state: AppState): string =
  ## The records database of now. A writable project with an id has its own, under the
  ## configuration folder (`<config>/records/projects/<id>-<folder hash>/records.vsdb`),
  ## created empty when it is not there. No project, a project with no id, and one open
  ## read-only keep the user's.
  if state.recordsHome.len > 0 and state.project.dir.len > 0 and not state.project.readOnly and
      isProjectId(state.project.doc.id):
    let key = projectKey(state.project.doc.id, canonicalFolder(state.project.dir))
    result = localDir(state.recordsHome, key) / WorkingName
  else:
    result = state.userRecordsPath

proc rebindRecords(state: var AppState) =
  ## Content ids belong to the database just left. Open files are looked up again in the one
  ## of now; the session's edits stay on screen.
  state.remembered.clear()
  state.bound.clear()
  state.parked.clear()
  for s in state.sessions:
    if not s.derived: state.identify(s)

proc adoptRecords(state: var AppState; force = false) =
  ## Opens the records database of now (`recordsWanted`) when it is not the one open. What is
  ## pending is handed to the one open first, so a write queued before the switch lands there,
  ## and that one is closed only after. A failed open of a project never reaches here. The same
  ## file is left as it is. `force` closes and opens it again without handing edits over:
  ## Import has replaced the file, or closed it and left the old one.
  if state.records.isNone: return
  let path = state.recordsWanted
  if path.len == 0 or (not force and path == state.recordsPath): return
  let kind = if path == state.userRecordsPath: skUser else: skProject
  if not force:
    state.sayUnwritten(state.handOverRecords(HandOverWait),
      "before the records database changed", stderrToo = false)
  if state.recordsStore != NoStore: discard state.records.closeStore(state.recordsStore)
  state.recordsPath = path
  (state.recordsState, state.recordsWhy, state.recordsSaid) = (ssOpening, "", false)
  state.recordsStore = state.records.openStore(path, kind)
  if state.recordsStore == NoStore:
    (state.recordsState, state.recordsWhy) = (ssUnavailable, "the store thread has stopped")
  if state.sessions.len > 0 or state.remembered.len > 0: state.rebindRecords()

proc reopenIfImportClosed(state: var AppState; store: StoreId) =
  ## A close Import gave up finished later. The same file is opened again, and only for the
  ## project that asked. Leaving that project clears the flag first, so this does not run.
  if not state.importReopenOnClose: return
  if store != state.importReopenStore or store == NoStore: return
  if state.project.dir != state.importFolder or state.importFolder.len == 0: return
  state.importReopenOnClose = false
  state.adoptRecords(force = true)

proc leaveProject(state: var AppState; restoreUser: bool; switchRecords = true) =
  ## Writes what the project open has pending (its document, its files'
  ## edits, its window arrangement), closes its files and survey, lets its
  ## lock go and goes back to the program's own store, presets and filters;
  ## with `restoreUser`, to the user's own window arrangement. With `switchRecords`, the
  ## records database becomes the user's once the project is gone. A project opening passes
  ## false: it switches once, to the project it installs.
  template p: untyped = state.project
  if p.dir.len == 0: return
  state.cancelShotStores()
  state.cancelSurveyDb()
  state.saveProject()
  if state.layoutSaved != state.layoutRev: state.saveArrangement()
  if p.surveyJob != NoJob and p.survey == srKeeping and p.doc.hasImport:
    state.log.add(sevWarning, "project", "The survey was still being copied into the project " &
      p.doc.name & ": the copy stops here, and is taken up when the project is next opened.")
  state.voidCrsAsks()
  state.clearSession()
  state.forgetFileMemory()
  state.resetDerived()
  for job in [p.surveyJob, p.lookJob, p.originalsJob]:
    if job != NoJob: discard state.jobs.cancel(job)
  state.releaseLock()
  state.refsHome = state.mainRefsHome
  state.refs = state.mainRefs
  state.refsLoaded = state.mainRefsLoaded
  state.chosenRef = state.settings.referenceId
  state.vibLayouts = state.settings.vibRoles
  inc state.refsRev
  var s = state.settings
  if p.doc.hasPresets: s.displayPresets = p.userPresets
  if p.doc.hasProcessing: s.plot.processing = p.userProcessing
  if p.doc.hasBreakModel: s.plot.display.breakModel = p.userBreakModel
  state.takeSettings(s)
  if restoreUser and p.userArrangement.len > 0:
    state.loaded = Layout(imgui: p.userArrangement, windows: p.userWindows)
    inc state.loads
    state.arrangement = p.userArrangement
    state.layoutSaved = state.layoutRev # the user's own, as saved
  if restoreUser:
    if state.windows != p.userWindows or state.keptWindows != p.userKeptWindows:
      state.windows = p.userWindows
      state.keptWindows = p.userKeptWindows
      inc state.windowsRev
    state.layoutSaved = state.layoutRev
    state.layoutOnDisk = p.userLayoutOnDisk
  # the project's sizes do not linger after it closes; the book just restored is adopted
  # once a survey is loaded again. Not a layout save.
  state.clearMapLayerChoices()
  state.adoptLoadedMap()
  let (job, jobDir, jobBy) = (p.job, p.jobDir, p.jobBy)
  state.project = ProjectState(job: job, jobDir: jobDir, jobBy: jobBy, surveyJob: NoJob,
    lookJob: NoJob, originalsJob: NoJob, revision: p.revision + 1)
  state.dropHeld(follow = false)
  state.forgetSaves()
  inc state.rulesRevision # (none now)
  state.importReopenOnClose = false
  inc state.folderCopySerial # a look still on its way for the closed project is dropped
  state.folderCopyState = ""
  state.folderCopyPending = false
  state.folderCopyAt = ""
  state.folderCopySize = ""
  state.localAt = ""
  if switchRecords: state.adoptRecords()

proc openProject(state: var AppState; dir: string; by: CommandOrigin; make = false;
    np = NewProject(); useSurvey = false) =
  ## Opens (with `make`, first makes) the project in folder `dir`, on a job
  ## (`openProjectWork`); `takeOpened` takes it in.
  template p: untyped = state.project
  if p.job != NoJob:
    state.log.add(sevWarning, "project", "The project " & p.jobDir.untitled & " is being " &
      "opened; " & dir.untitled & " waits until it is (one at a time).")
    return
  if not make and p.dir == dir:
    state.log.add(sevInfo, "project", "The project " & p.doc.name & " is open already.")
    return
  # a browse or show of a project folder reaches here after the door admitted the
  # listing. Opening the project is a keep: below keep, no job, so no lock file.
  if not make and by != coWindow and state.agentLevel < alKeep:
    state.ignore(Command(kind: ckOpenProject, origin: by), needsKeepWords(state.agentLevel))
    return
  p.job = state.jobs.submit(JobSpec(title: (if make: "Make the project " else:
    "Open the project ") & dir.untitled, lane: jlInteractive),
    openProjectWork(dir, state.inbox.poster, make, np, addr state.disk, state.recordsHome))
  (p.jobDir, p.jobBy, p.useSurvey) = (dir, by, useSurvey)

proc surveyPlaces(state: AppState): seq[FilePlace] =
  ## One `FilePlace` a kept survey file, for `restoreWork`: the map's system, and a source
  ## the user chose for the copy or its original, else the system kept on the copy. The job
  ## fills a missing source from the header text the store kept. No file is read.
  template p: untyped = state.project
  for c in p.doc.survey:
    result.add state.placeOfSurvey(p.dir.partOf(c.copy))

proc restoreSurvey(state: var AppState; layers: bool) =
  ## Makes the project's survey from its `survey.bin` (`restoreWork`), with
  ## `layers` its map's layers too, placed into the project's system.
  template p: untyped = state.project
  p.survey = srLoading
  p.surveyJob = state.jobs.submit(JobSpec(title: "Load the project's survey",
    lane: jlBackground, exclusive: @[p.dir.partOf(SurveyFolder)]),
    restoreWork(p.dir, p.doc, layers, state.surveyPlaces, state.inbox.poster))
  inc p.revision

proc keepSurvey(state: var AppState; files: seq[JoinFile]; resume: seq[ImportFile] = @[];
    before: seq[SurveyCopy] = @[]) =
  ## Copies survey files `files` into the project and writes its
  ## `survey.bin` (`keepSurveyWork`). The copies of the files in `before` (the document's
  ## survey as it was, when it is not what is in `p.doc.survey`) that stay out are removed.
  template p: untyped = state.project
  if p.surveyJob != NoJob: discard state.jobs.cancel(p.surveyJob)
  p.survey = srKeeping
  let found = p.folders.filterIt(it.state == psFound).mapIt(it.path)
  p.surveyJob = state.jobs.submit(JobSpec(title: "Keep the survey in the project",
    lane: jlBackground, exclusive: @[p.dir.partOf(SurveyFolder)]), keepSurveyWork(p.dir, files,
    (if before.len > 0: before else: p.doc.survey), state.inbox.poster, resume, found))
  inc p.revision

proc markImporting(state: var AppState; files: seq[JoinFile]) =
  ## Writes the import to the project document at once (its files, as
  ## their originals, with the options and units): a close or a quit before
  ## the copy is whole leaves it there, and the next open copies it.
  template p: untyped = state.project
  p.doc.importing.setLen 0
  for f in files:
    if p.doc.importing.len < 4096:
      p.doc.importing.add ImportFile(kind: f.kind, role: f.role, original: placeOf(p.dir, f.path))

func holdsO(l: SurveyLayer): bool {.inline.} =
  ## Whether survey layer `l` holds O records (receiver-domain relations).
  l.origin == loSurveyFile and l.relationRuns > l.xRuns

const
  MadeFolder = "made" ## in the project's survey folder: the O files the program makes
  MadeCopy = SurveyFolder & "/" & MadeFolder & "/"

func madeIn(dir: string): string {.inline.} =
  dir.partOf(SurveyFolder) / MadeFolder

func isMadeCopy(c: SurveyCopy): bool {.inline.} =
  ## Whether the survey copy `c` is an O file the program made: it was copied from the
  ## project's own `survey/made` folder (an older project without such a mark names the
  ## same place).
  c.original.path.startsWith(MadeCopy)

func isMadeO(state: AppState; l: SurveyLayer): bool =
  ## Whether survey layer `l` is the O file the program made for the project: never one the
  ## user chose.
  if not l.holdsO or state.project.dir.len == 0: return false
  if l.path.startsWith(state.project.dir.madeIn & DirSep): return true
  for c in state.project.doc.survey:
    if c.isMadeCopy and state.project.dir.partOf(c.copy) == l.path: return true

func isMadePath*(state: AppState; path: string): bool =
  ## Whether the survey file `path` is the O file the program made for the project's X file.
  let i = state.survey.findFile(path)
  i >= 0 and state.isMadeO(state.survey.layers[i])

func xIdentity(state: AppState; l: SurveyLayer): string =
  ## The X file of layer `l` as it was read: its path, size and modification time; for a
  ## project's copy, its original's as the copy was made.
  var (path, size, modified) = (l.path, l.size, l.modified)
  for c in state.project.doc.survey:
    if state.project.dir.len > 0 and state.project.dir.partOf(c.copy) == l.path:
      (path, size, modified) = (c.original.absolute, c.size, c.modified)
  path & '\t' & $size & '\t' & $modified.toUnix & '.' & $modified.nanosecond

func keepsX(p: ProjectState; path: string): bool =
  ## Whether the project's survey (its document) has the file `path` (an original or a copy)
  ## among the files the user chose.
  for c in p.doc.survey:
    if not c.isMadeCopy and c.copy notin p.unused and
        (p.dir.partOf(c.copy) == path or c.original.absolute == path):
      return true

proc dropMadeLayers(state: var AppState) =
  ## The O file made before is taken off the map: its X file is not the survey's any more.
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.len:
    if state.isMadeO(state.survey.layers[i]): ids.add state.survey.layers[i].id
  for id in ids: discard state.survey.remove(id)
  if ids.len > 0: state.pruneDerived()

proc planO(state: AppState; j: Joining): AutoOPlan =
  ## The O file the import `j`, ending, is to make: it brought X records and none of the
  ## files chosen holds O records (an O file the program made is never one the user chose; no
  ## source here when it did not). With a project the user has open and may write to it is
  ## made into the project's folder, replacing the survey's O file; else none is made
  ## (`why` says why).
  if j.auto or j.carried or j.outcome notin {joJoined, joNothing, joMapOnly} or
      state.autoJob != NoJob: return
  var chosenO = false
  for f in j.files:
    let i = if f.kind == jkSps: state.survey.findFile(f.path) else: -1
    if i >= 0:
      template l: untyped = state.survey.layers[i]
      if l.holdsO:
        if not state.isMadeO(l): chosenO = true
      elif l.xRuns > 0:
        result.sources.add f.path
        result.names.add f.path.extractFilename
        result.geometries.add l.relations
        result.identity.add state.xIdentity(l) & '\n'
  if chosenO or result.sources.len == 0:
    reset(result)
    return
  let first = result.sources[0].extractFilename
  var name = result.sources[0].splitFile.name & OFileExt
  if name == first: name = result.sources[0].splitFile.name & ".o" & OFileExt
  let p = state.project
  if p.dir.len > 0 and not p.readOnly and keeps(j.by):
    result.staging = p.dir.madeIn / name
    result.projectDir = p.dir
  else:
    result.why = if p.dir.len == 0: "no project is open"
      elif p.readOnly: "the project is read-only"
      else: "an agent's import writes no file"
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.holdsO and result.previous.len == 0 and not j.files.anyIt(it.path == l.path):
      result.previous = l.name

proc makeO(state: var AppState; plan: AutoOPlan) =
  ## Starts the job that makes the O file of `plan` (`autoOWork`); its end loads the file and
  ## the project keeps it (`finishAutoO`). The O file made before is off the map at once, also
  ## when none is made (no project to keep it in, read-only, an agent's import).
  state.dropMadeLayers()
  if plan.staging.len == 0:
    let said = "No O file is made (" & plan.why & "): receiver gathers and the receiver-side " &
      "reports take the receivers' shots from the X records."
    state.oOutcome = said
    state.oPath = ""
    state.log.add(sevInfo, "O file", said)
    return
  state.autoSink = AutoOSink(sources: plan.sources, targets: @[plan.staging])
  state.autoPlan = plan
  state.oOutcome = ""
  state.oPath = ""
  state.log.add(sevInfo, "O file", "The import brought X records and no O records: making " &
    "the O file from the X records of " & plan.names.join(", ") & " into the project.")
  var addresses: seq[ptr SurveyGeometry]
  for g in plan.geometries: addresses.add addr g[]
  state.autoJob = state.jobs.submit(autoOSpec(plan.names[0],
    @[plan.projectDir.partOf(SurveyFolder)]), autoOWork(addresses, addr state.autoSink[]))
  for g in plan.geometries: state.holdGeometry(state.autoJob, g)
  state.holdRef(state.autoJob, state.autoSink)

proc keepMadeO(state: var AppState; path: string; sources: seq[string]) =
  ## The made O file `path` (of the X files `sources`) is loaded: the project keeps it among its
  ## survey files, in place of the O file it made before. A survey job under way (an import's
  ## keep) is never cancelled for it: it is kept once that job has ended (`keepWaitingO`), on
  ## top of the survey as it is then; when that survey's X file is another, it is dropped.
  template p: untyped = state.project
  if p.dir.len == 0 or p.readOnly or not path.startsWith(p.dir.madeIn & DirSep): return
  if p.surveyJob != NoJob:
    state.madeWaits = path
    state.autoFor = sources
    return
  if not sources.allIt(p.keepsX(it)):
    state.dropMadeLayers()
    state.log.add(sevWarning, "O file", path.extractFilename & " is not kept in the project: " &
      "the survey's X file is not the one it was made from any more.")
    return
  var files: seq[JoinFile] = @[]
  for c in p.doc.survey:
    if not c.isMadeCopy and c.copy notin p.unused:
      files.add JoinFile(path: p.dir.partOf(c.copy), kind: c.kind, role: c.role)
  files.add JoinFile(path: path, kind: jkSps)
  state.keepSurvey(files)

proc keepWaitingO(state: var AppState) =
  ## The project's survey job ended: the made O file that waited for it is kept now.
  if state.madeWaits.len > 0 and state.project.surveyJob == NoJob:
    let path = move state.madeWaits
    state.madeWaits = ""
    let sources = move state.autoFor
    state.autoFor = @[]
    state.keepMadeO(path, sources)

proc keepImport(state: var AppState) =
  ## The import ending now, the user's, kept in the project open: its files
  ## copied in, its options and units; its geometry joins the files opened
  ## next.
  template j: untyped = state.joining
  template p: untyped = state.project
  if p.dir.len == 0 or p.readOnly or not keeps(j.by) or
      j.outcome notin {joJoined, joNothing, joMapOnly}:
    return
  # what the project keeps is what the map holds: a file whose kind another file took is
  # left out
  var kept: seq[JoinFile] = @[]
  for f in j.files:
    if f.kind == jkCsv or state.survey.findFile(f.path) >= 0: kept.add f
    else:
      state.log.add(sevWarning, "project", f.path.extractFilename & " is not kept in the " &
        "project: it is not loaded" &
        (if state.contentsListed(f.path) * state.survey.held != {}: ", another file holds " &
          "its kind of record." else: "."))
  if kept.len == 0: return
  j.files = kept
  p.doc.options = j.options
  p.doc.units = j.units
  p.doc.notes = j.survey.notes
  p.doc.imported = getTime()
  if not j.geometry.isNil and j.relations.isNil: # (stations and relations in one)
    state.adoptSurveyGeometry(j.geometry, j.survey)
  state.markImporting(j.files)
  state.projectChanged()
  state.keepSurvey(j.files)
  state.log.add(sevInfo, "project", "The survey (" & fileNames(j.files) & ") is being copied " &
    "into the project " & p.doc.name & ": it is not imported again. If the project is closed " &
    "or the program quits first, the copy is taken up at the next open.")

proc lookAtOriginals(state: var AppState) =
  ## Looks at the survey originals on a job of the hashes' lane, with
  ## progress and a cancel (`originalsWork`): no open waits for them.
  template p: untyped = state.project
  if p.originalsJob != NoJob: discard state.jobs.cancel(p.originalsJob)
  if p.doc.survey.len == 0:
    p.originals.setLen 0
    return
  p.originals = p.doc.survey.mapIt(OriginalLook(state: osLooking))
  p.originalsJob = state.jobs.submit(JobSpec(title: "Look at the survey's original files",
    lane: jlOriginals), originalsWork(p.dir, p.doc, state.inbox.poster))
  inc p.revision

proc lookAgain(state: var AppState) =
  template p: untyped = state.project
  if p.lookJob != NoJob: discard state.jobs.cancel(p.lookJob)
  p.lookJob = state.jobs.submit(JobSpec(title: "Look at the project's folders",
    lane: jlInteractive), lookWork(p.dir, p.doc, state.inbox.poster))

proc sayOriginals(state: var AppState) =
  ## Says which survey originals changed since they were copied in, and
  ## offers "Update from the original" (never done unasked).
  template p: untyped = state.project
  var changed: seq[string] = @[]
  for i, o in p.originals:
    if o.state == osChanged and i < p.doc.survey.len: changed.add o.path.extractFilename
  p.offer = changed.len > 0 and not p.readOnly
  if changed.len > 0:
    state.log.add(sevWarning, "project", (if changed.len == 1: changed[0] & " has" else:
      changed.join(", ") & " have") & " changed since " & (if changed.len == 1: "it was" else:
      "they were") & " copied into the project " & p.doc.name & "; the project uses its " &
      "copy until you choose Update from the original (the Project window).")

proc vendorFolders(state: AppState): seq[VendorFolder] =
  ## The folders the maps are loaded from, in order of preference: the
  ## project's, then those the frontend gave.
  if state.project.dir.len > 0:
    result.add VendorFolder(dir: state.project.dir.partOf(VendorFolderName), origin: voProject)
  result.add state.vendor.folders

proc reloadVendorMaps(state: var AppState; loud = false) =
  ## Reads the vendor header maps again, on a job; `takeVendor` takes them in.
  ## A load that says what the one before did (a project opened without maps of
  ## its own) is quiet unless it was asked for (`loud`).
  state.vendor.loud = loud
  inc state.vendor.asked
  state.vendor.job = state.jobs.submit(JobSpec(title: "Read the vendor header maps",
    lane: jlInteractive), vendorWork(state.vendorFolders, state.vendor.asked,
    state.inbox.poster))

proc setVendorFolders*(state: var AppState; folders: sink seq[VendorFolder]) =
  ## The folders to load vendor header maps from besides the project's (the
  ## user's settings folder, beside the program, the environment's), in order
  ## of preference; loads them.
  state.vendor.folders = folders
  state.reloadVendorMaps()

proc gridFolders*(state: AppState): seq[string] =
  ## The folders coordinate transformation grid files are looked for in, in
  ## order of preference: the open project's `grids` (listed whether it is
  ## there or not, as the project's vendor maps are), then those the frontend gave.
  if state.project.dir.len > 0:
    result.add state.project.dir.partOf(GridsFolder)
  result.add state.gridDirs

proc setGridFolders*(state: var AppState; dirs: sink seq[string]) =
  ## The folders to look for grid files in besides the project's (the user's
  ## settings folder, beside the program), in order of preference.
  state.gridDirs = dirs

func missingMap(state: AppState): bool =
  ## The project names a vendor map that is not among those loaded.
  if state.vendor.choice.mode != vmNamed: return false
  for m in state.vendor.load.maps:
    if m.name == state.vendor.choice.name: return false
  true

func missingWords(state: AppState): string =
  "The project's vendor map " & state.vendor.choice.name & " is not among the vendor " &
    "header maps loaded: no vendor block is decoded in this project, and the choice is " &
    "kept (it is used again when the map is there)."

proc rereadKinds(state: var AppState)

proc refetchVendorLines(state: var AppState) =
  ## The panels with a vendor field on a display line read it again: the maps
  ## it was read with are not the ones in force (the reader drops its columns).
  for k in 0 ..< state.panels.len:
    if state.panels[k].layers.len > 0 and
        state.panels[k].layers[0].order.anyIt(it.field == hfVendor):
      state.reorder(k) # the sort reads the columns again, then the view is asked for
    elif state.panels[k].shownFields.anyIt(it.field == hfVendor):
      state.refetch(k, keepTiles = true)

proc takeVendor(state: var AppState; m: sink Msg) =
  ## A load of the vendor maps: made the registry in force under the project's
  ## rule, and said in a line of Messages each (what it loaded, what it left
  ## out, and why).
  if m.vendorGen < state.vendor.asked: return # a newer load is on its way
  state.vendor.job = NoJob
  state.vendor.load = move m.vendorLoad
  inc state.vendor.gen
  state.ownHeaders.setLen 0 # (read with the maps before: the record's check reads them again)
  template load: untyped = state.vendor.load
  publishVendors(load.registry, state.vendor.choice)
  state.refetchVendorLines()
  state.rereadKinds()
  state.vendor.mismatched.setLen 0
  var said: seq[(Severity, string, string)] = @[]
  if load.maps.len > 0:
    said.add (sevInfo, load.summaryLine & ".", "")
  elif load.folders.len > 0:
    said.add (sevInfo, "No vendor header maps found (looked in " & load.foldersText &
      "): the vendor blocks of a file stay as bytes.", "")
  for p in load.problems: said.add (sevWarning, p.problemLine, p.file)
  for line in load.shadowed: said.add (sevInfo, "The vendor header map " & line & ".", "")
  if state.missingMap: said.add (sevWarning, state.missingWords, "")
  var signature = ""
  for (_, text, _) in said: signature.add text & "\n"
  if state.vendor.loud or signature != state.vendor.lastSaid:
    for (severity, text, file) in said:
      # (no map anywhere is said once, however many loads find none)
      if text.startsWith("No vendor header maps found") and state.vendor.saidNone: continue
      state.log.add(severity, "vendor maps", text, Location(file: file))
  state.vendor.saidNone = load.maps.len == 0
  state.vendor.lastSaid = signature

proc storeVibProfile(state: var AppState; origin: CommandOrigin; p: VibQcProfile) =
  ## Keeps `p` in the project's document when the origin may store a keep and
  ## the project can be written. An agent at change holds it for this run only.
  ## An agent below change does not take it. `profileNoted` is set when the
  ## profile in effect accepts it, including when it is already `p`.
  if not state.inProject:
    state.log.add(sevWarning, "vibrator QC",
      "No project is open: the vibrator QC profile was not stored.")
    return
  if origin != coWindow and state.agentLevel < alChange:
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC profile was not stored.")
    return
  if origin != coWindow and not stores(origin, knKeep, state.agentLevel):
    if not state.vibProfileOverlay.on:
      state.vibProfileOverlay = Overlay[VibQcProfile](on: true,
        value: state.project.doc.vibProfile)
    state.vibProfileOverlay.on = true
    state.vibProfileOverlay.value = p
    state.notKept = true
    state.profileNoted = true
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC profile was not stored.")
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "vibrator QC",
      "The project is read-only: the vibrator QC profile was not stored.")
    return
  if state.vibProfileOverlay.on: state.vibProfileOverlay.value = p
  if not state.project.doc.hasVibProfile or state.project.doc.vibProfile != p:
    state.project.doc.vibProfile = p
    state.project.doc.hasVibProfile = true
    state.projectChanged()
  if state.vibProfileOverlay.on and state.vibProfileOverlay.value == state.project.doc.vibProfile:
    state.vibProfileOverlay.on = false
  state.profileNoted = true

proc storeVibWeights(state: var AppState; origin: CommandOrigin; w: VibJobWeights) =
  ## Keeps `w` in the project's document when the origin may store a keep and
  ## the project can be written. An agent at change holds the weights for this
  ## run only. An agent below change does not take them. A NaN weight is not
  ## set. The core compares these with a file's header and never applies them.
  if not state.inProject:
    state.log.add(sevWarning, "vibrator QC",
      "No project is open: the vibrator QC weights were not stored.")
    return
  if origin != coWindow and state.agentLevel < alChange:
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC weights were not stored.")
    return
  if origin != coWindow and not stores(origin, knKeep, state.agentLevel):
    if not state.vibWeightsOverlay.on:
      state.vibWeightsOverlay = Overlay[VibJobWeights](on: true,
        value: state.project.doc.vibJobWeights)
    state.vibWeightsOverlay.on = true
    state.vibWeightsOverlay.value = w
    state.notKept = true
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC weights were not stored.")
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "vibrator QC",
      "The project is read-only: the vibrator QC weights were not stored.")
    return
  if state.vibWeightsOverlay.on: state.vibWeightsOverlay.value = w
  if state.project.doc.vibJobWeights != w:
    state.project.doc.vibJobWeights = w
    state.projectChanged()
  if state.vibWeightsOverlay.on and state.vibWeightsOverlay.value ==
      state.project.doc.vibJobWeights:
    state.vibWeightsOverlay.on = false

proc storeQcLimits(state: var AppState; cmd: Command) =
  ## Keeps the parts `cmd` names in the project, or gives a named group back to
  ## the program. A part not named stays. No project, an agent below keep, a
  ## read-only project, or a value out of range stores nothing: the last refuses
  ## the whole command. A group both stored and given back refuses the command.
  ## Giving back a group that is not set changes nothing and says nothing.
  ## Unknown children of a cleared group stay, and are written back inside it.
  if not state.inProject:
    state.log.add(sevWarning, "QC limits",
      "No project is open: the QC limits were not stored.")
    return
  if state.refuseBelowKeep(cmd): return
  if state.project.readOnly:
    state.log.add(sevWarning, "QC limits",
      "The project is read-only: the QC limits were not stored.")
    return
  if (cmd.qcSetAmplitude and cmd.qcClearAmplitude) or
      (cmd.qcSetNoise and cmd.qcClearNoise) or
      (cmd.qcSetTolerance and cmd.qcClearTolerance):
    state.ignore(cmd, "a group cannot be stored and given back in the same command")
    return
  let why = limitsProblem(cmd.qcSetAmplitude, cmd.qcSetNoise, cmd.qcSetTolerance,
    cmd.qcAmplitude, cmd.qcNoise, cmd.qcPositionTolerance)
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var next = state.project.doc.qcLimits
  if cmd.qcSetAmplitude:
    next.hasAmplitude = true
    next.amplitude = cmd.qcAmplitude.keptAmplitude
    next.amplitudeSet = {AmpKept.low .. AmpKept.high}
  if cmd.qcSetNoise:
    next.hasNoise = true
    next.noise = cmd.qcNoise
    next.noiseSet = {NoiseKept.low .. NoiseKept.high}
  if cmd.qcSetTolerance:
    next.hasPositionTolerance = true
    next.positionTolerance = cmd.qcPositionTolerance
  if cmd.qcClearAmplitude and next.hasAmplitude:
    next.hasAmplitude = false
    next.amplitude = AmplitudeParams()
    next.amplitudeSet = {}
  if cmd.qcClearNoise and next.hasNoise:
    next.hasNoise = false
    next.noise = NoiseSettings()
    next.noiseSet = {}
  if cmd.qcClearTolerance and next.hasPositionTolerance:
    next.hasPositionTolerance = false
    next.positionTolerance = 0
  if next != state.project.doc.qcLimits:
    state.project.doc.qcLimits = next
    state.projectChanged()

proc setVendorChoice(state: var AppState; origin: CommandOrigin; c: VendorChoice) =
  ## The project's rule for the vendor maps: kept in its document when the user
  ## chose it (an agent's is for the session), used from now on by every file.
  if c == state.vendor.choice: return
  state.vendor.choice = c
  if keeps(origin) and not state.project.readOnly:
    state.project.doc.vendorChoice = c
    state.projectChanged()
  elif keeps(origin):
    state.log.add(sevWarning, "vendor maps", "The project is read-only: this choice is for " &
      "this run only.")
  publishVendors(state.vendor.load.registry, c)
  state.refetchVendorLines()
  state.vendor.mismatched.setLen 0
  inc state.vendor.gen
  state.rereadKinds()
  state.log.add(sevInfo, "vendor maps", (case c.mode
    of vmAutomatic: "The project's vendor map is automatic: every map loaded is offered, the " &
      "most specific that matches a file decodes it."
    of vmNone: "The project uses no vendor map: no vendor block is decoded."
    of vmNamed: "The project uses the vendor map " & c.name & " alone."))
  if state.missingMap: state.log.add(sevWarning, "vendor maps", state.missingWords)

func vendorLoad*(state: AppState): lent VendorLoad {.inline.} =
  ## The vendor maps loaded, what they apply to and what went wrong.
  state.vendor.load

func vendorChoice*(state: AppState): VendorChoice {.inline.} =
  ## The project's rule for the vendor maps; automatic outside a project.
  state.vendor.choice

func vendorGen*(state: AppState): int {.inline.} =
  ## How many loads of the maps were taken in; a decode made with an earlier one is stale.
  state.vendor.gen

proc takeOpened(state: var AppState; m: sink Msg) =
  ## A project opened (or made) by its job: the session becomes its own.
  template p: untyped = state.project
  template news: untyped = m.news
  if m.job != p.job:
    if news.lock.locked:
      discard state.jobs.submit(JobSpec(title: "Let the project go", lane: jlInteractive,
        cancellable: false), unlockWork(stageRelease(news.dir, news.lock)))
    return
  p.job = NoJob
  let by = p.jobBy
  let useSurvey = p.useSurvey
  let dir = news.dir
  if news.failure.len > 0:
    state.log.add(sevError, "project", "Cannot " & (if news.created: "make" else: "open") &
      " the project " & dir & ": " & news.failure & ".")
    return
  let wasIn = p.dir.len > 0
  var wasMarks: seq[(string, string)] = @[]
  for j, s in state.sessions:
    if not s.derived:
      wasMarks.add (s.diskPath, marksKey(state.planReferenceOf(j).marked))
  let userArrangement = if wasIn: p.userArrangement else: state.arrangement
  let userWindows = if wasIn: p.userWindows else: state.windows
  let userKeptWindows = if wasIn: p.userKeptWindows else: state.keptWindows
  let userPresets = if wasIn and p.doc.hasPresets: p.userPresets else: state.settings.displayPresets
  let userProcessing = if wasIn and p.doc.hasProcessing: p.userProcessing
                       else: state.settings.plot.processing
  let userBreakModel = if wasIn and p.doc.hasBreakModel: p.userBreakModel
                       else: state.settings.plot.display.breakModel
  # captured before a project save, which is another file; a save of the user's own
  # below may learn that its file will exist
  var userLayoutOnDisk = if wasIn: p.userLayoutOnDisk else: state.layoutOnDisk
  if wasIn: state.leaveProject(restoreUser = false, switchRecords = false)
  elif not news.created:
    state.saveProject()
    if state.layoutSaved != state.layoutRev: state.saveArrangement() # the user's own
    userLayoutOnDisk = state.layoutOnDisk
    state.clearSession()
    state.forgetFileMemory()
  elif state.layoutSaved != state.layoutRev:
    state.saveArrangement()
    userLayoutOnDisk = state.layoutOnDisk
  if news.created and wasIn: discard
  elif news.created:
    # handed to the user's database, then forgotten: not shown, and not copied in
    state.forgetFileMemory()
  let carried = if not wasIn and news.created: p.doc.stationMoves else: StationMoves()
  let carriedRules = if not wasIn and news.created: p.doc.traceRules else: TraceRules()
  let carriedSensors = if not wasIn and news.created: p.doc.sensors else: SensorTable()
  # made with no project open and not carried into an existing one: said below
  let (droppedMoves, droppedRules) =
    if not wasIn and not news.created: (p.doc.stationMoves.len, p.doc.traceRules.len)
    else: (0, 0)
  p = ProjectState(dir: dir, doc: move news.doc, lock: news.lock, owner: news.owner,
    folders: move news.folders, originals: move news.originals, by: by,
    userArrangement: userArrangement, userWindows: userWindows,
    userKeptWindows: userKeptWindows, userLayoutOnDisk: userLayoutOnDisk,
    userPresets: userPresets,
    userProcessing: userProcessing, userBreakModel: userBreakModel, surveyJob: NoJob,
    lookJob: NoJob, originalsJob: NoJob, job: NoJob, revision: p.revision + 1)
  state.dropHeld()
  state.voidCrsAsks()
  state.forgetSaves()
  inc state.rulesRevision # (the project's rules are another list now)
  p.readOnly = not p.lock.locked or p.doc.version > ProjectVersion
  state.adoptRecords()
  p.whyReadOnly = if not p.lock.locked and p.lock.failure.len > 0:
                    "the project's lock file cannot be opened (" & p.lock.failure & ")"
                  elif not p.lock.locked: news.owner.words & " has it open"
                  elif p.doc.version > ProjectVersion: "a newer viewSEG made it"
                  else: ""
  if carried.len > 0 and not p.readOnly:
    p.doc.stationMoves = carried # (the open files already follow them)
    state.projectChanged()
  if carriedRules.len > 0 and not p.readOnly:
    p.doc.traceRules = carriedRules
    state.projectChanged()
  if carriedSensors.len > 0 and not p.readOnly:
    p.doc.sensors = carriedSensors
    state.projectChanged()
  inc p.revision
  if state.refsHome == state.mainRefsHome:
    state.mainRefs = state.refs
    state.mainRefsLoaded = state.refsLoaded
  state.refsHome = referencesFolder(dir)
  state.refs = ReferenceIndex()
  state.refsLoaded = false
  state.chosenRef = p.doc.referenceId
  state.vibLayouts = p.doc.vibRoles
  inc state.refsRev
  state.loadReferences(state.refsHome, main = false)
  state.change(by, s):
    s.recentProjects.addRecent(dir, MaxRecent)
    s.lastProject = dir
  var s = state.settings
  if p.doc.hasPresets: s.displayPresets = p.doc.displayPresets
  if p.doc.hasProcessing: s.plot.processing = p.doc.processing
  if p.doc.hasBreakModel: s.plot.display.breakModel = p.doc.breakModel
  state.takeSettings(s)
  if news.layoutFound:
    if news.layout.len > 0:
      state.loaded = Layout(imgui: news.layout, windows: news.windows)
      inc state.loads
      state.arrangement = news.layout
    state.takeWindows(news.windows)
    state.layoutSaved = state.layoutRev
  elif not p.readOnly and state.arrangement.len > 0:
    state.takeWindows(WindowBook())
    inc state.layoutRev # the windows as they are, the project's own from now on
    state.layoutAt = getMonoTime()
  else:
    state.takeWindows(WindowBook())
  state.layoutOnDisk = news.layoutFound
  state.logProblems("project", news.problems)
  if p.doc.hasVibProfile and p.doc.vibProfile.hundredConflict.len > 0:
    state.log.add(sevWarning, "project", p.doc.vibProfile.hundredConflict)
  state.vendor.choice = p.doc.vendorChoice
  state.reloadVendorMaps()
  state.log.add(sevInfo, "project", (if news.created: "Made the project " else:
    "Opened the project ") & p.doc.name & " (" & dir & ")" &
    (if p.readOnly: ", read-only: " & p.whyReadOnly & "; nothing is written to it" else: "") &
    ".")
  state.askFolderCopy()
  if carried.len > 0:
    state.log.add(sevInfo, "project", plural(carried.len, "station move") & " made before the " &
      "project " & (if carried.len == 1: "is" else: "are") & (if p.readOnly: " not kept in it " &
      "(it is read-only): they hold for this run only" else: " kept in it") & ".")
  for (n, what) in [(droppedMoves, "station move"), (droppedRules, "trace rule")]:
    if n > 0:
      state.log.add(sevWarning, "project", plural(n, what) & " made with no project open " &
        (if n == 1: "is" else: "are") & " dropped: the project's own hold.")
  if carriedRules.len > 0:
    state.log.add(sevInfo, "project", plural(carriedRules.len, "trace rule") & " made before " &
      "the project " & (if carriedRules.len == 1: "is" else: "are") &
      (if p.readOnly: " not kept in it (it is read-only) and " & (if carriedRules.len == 1:
        "is" else: "are") & " dropped" else: " kept in it") & ".")
  var missing: seq[string] = @[]
  var first = ""
  for i, f in p.folders:
    if f.state == psFound and first.len == 0: first = f.path
    elif f.state == psMissing and i < p.doc.data.len: missing.add p.doc.data[i].displayName
  if missing.len > 0:
    state.log.add(sevWarning, "project", "The data " & (if missing.len == 1: "folder " &
      missing[0] & " is" else: "folders " & missing.join(", ") & " are") & " not where the " &
      "project last found " & (if missing.len == 1: "it" else: "them") & ": Locate... in the " &
      "Project window says where " & (if missing.len == 1: "it is" else: "they are") & " now.")
  if not news.created and first.len > 0:
    # the folder the Files panel listed last in this project, else its first data folder
    # (the scan finds out whether the last one is still there)
    let start = p.lastFolderStart(first)
    state.lastFolderTried = (start, if start != first: first else: "")
    state.startListing(@[start], start, "", by)
  state.lookAtOriginals()
  if p.doc.hasImport:
    # An import was being copied in when the project was closed or the
    # program quit: copied again from the originals.
    if p.readOnly:
      p.survey = srFailed
      p.surveyNote = "a survey was being copied in, and the project is read-only"
    else:
      var files: seq[JoinFile] = @[]
      for f in p.doc.importing: files.add JoinFile(kind: f.kind, role: f.role)
      p.layersAfterKeep = true
      state.log.add(sevInfo, "project", "The survey of the project " & p.doc.name & " was " &
        "being copied in when it was last open: it is copied again now.")
      state.keepSurvey(files, p.doc.importing)
  elif p.doc.hasSurvey:
    if news.storeThere: state.restoreSurvey(layers = true)
    else:
      # The survey kept is not there (a copy without it): made again from the copies.
      var files: seq[JoinFile] = @[]
      for c in p.doc.survey:
        files.add JoinFile(path: dir.partOf(c.copy), kind: c.kind, role: c.role)
      if p.readOnly:
        p.survey = srFailed
        p.surveyNote = "survey.bin is not there, and the project is read-only"
        state.drainProjectMoves()
      else:
        p.layersAfterKeep = true
        state.keepSurvey(files)
  if news.created and useSurvey:
    var files: seq[JoinFile] = @[]
    for i in 0 ..< state.survey.layers.len:
      template l: untyped = state.survey.layers[i]
      if l.origin == loSurveyFile:
        files.add JoinFile(path: l.path, kind: if l.kind == fkP1: jkP1 else: jkSps)
    if files.len > 0:
      p.doc.options = state.settings.join
      if state.joins.len > 0:
        template last: untyped = state.joins[^1]
        p.doc.units = last.units
        p.doc.notes = last.survey.notes
        if not last.geometry.isNil and last.relations.isNil:
          state.adoptSurveyGeometry(last.geometry, last.survey)
      p.doc.imported = getTime()
      if p.readOnly:
        state.log.add(sevWarning, "project", "The survey is not kept in the project " &
          p.doc.name & ": it is open read-only (" & p.whyReadOnly & ").")
      else:
        state.markImporting(files)
        state.projectChanged()
        state.keepSurvey(files)
  if news.created:
    for s in state.sessions:
      if state.surveyMatchable and not s.gathered and state.joinedOf(s.id) < 0:
        p.queue.add s.id
    state.queueOpenMoves()
  if news.created and not wasIn: state.dropShotLogs()
  state.loadStoredShotLogs()
  # The project's edits are in place. An open file whose marks are not those its
  # correlated view was made with is asked for again, as a mark changed by hand.
  for (path, was) in wasMarks:
    let oi = state.originIndex(path)
    if oi >= 0 and marksKey(state.planReferenceOf(oi).marked) != was:
      state.askCorrelateAgain(path)
  state.loadProjectUnderlays()

proc takeKept(state: var AppState; m: sink Msg) =
  ## The survey copied into the project and `survey.bin` written.
  template p: untyped = state.project
  template news: untyped = m.news
  if m.job != p.surveyJob or news.dir != p.dir: return
  p.surveyJob = NoJob
  inc p.revision
  let layers = p.layersAfterKeep
  p.layersAfterKeep = false
  for why in news.refused: state.log.add(sevWarning, "project", "The survey copy " & why & ".")
  if news.keptFailure.len > 0:
    p.rebuilding = false
    # An update that was refused leaves the survey as it was, on the map.
    p.survey = if news.updated and not p.geometry.isNil: srLoaded else: srFailed
    p.surveyNote = news.keptFailure
    if p.doc.hasImport: # not taken up again at every open: the user imports it again
      p.doc.importing.setLen 0
      state.projectChanged()
    state.log.add(sevError, "project", "The survey could not be kept in the project " &
      p.doc.name & ": " & news.keptFailure & ".")
    if p.survey == srFailed: state.drainProjectMoves()
    state.keepWaitingO()
    return
  var gone: seq[string] = @[]
  if not news.updated:
    for c in p.doc.survey:
      if news.copies.allIt(it.copy != c.copy): gone.add c.copy.extractFilename
  let before = p.doc.store
  let earlier = p.doc.survey
  p.doc.survey = move news.copies
  p.doc.store = news.store
  p.doc.importing.setLen 0
  state.stampChosenCopies(earlier)
  state.projectChanged()
  if gone.len > 0:
    var said = "No longer in the survey: " & gone.join(", ") & "."
    if before.splitKnown and before.relations > 0 and news.store.relations == 0:
      said.add " The survey now has no X records."
    if before.splitKnown and before.receiverRelations > 0 and news.store.receiverRelations == 0:
      said.add " The survey now has no O records."
    state.log.add(sevWarning, "project", said)
  state.log.add(sevInfo, "project", (if news.updated: "The survey files that changed were " &
    "copied into the project again; the survey" else: "The survey") & " is kept in the project " &
    p.doc.name & " (" & $p.doc.survey.len & (if p.doc.survey.len == 1: " file" else: " files") &
    ", " & formatSize(news.store.bytes, includeSpace = true) & ").")
  state.lookAgain()
  state.lookAtOriginals() # its originals, as copied now
  if news.updated:
    state.remakeO = true
    state.restoreSurvey(layers = true)
  elif p.geometry.isNil or p.rebuilding: state.restoreSurvey(layers = layers)
  else: p.survey = srLoaded
  for s in state.sessions:
    if not s.gathered and state.joinedOf(s.id) < 0 and s.id notin p.queue:
      p.queue.add s.id
  state.keepWaitingO() # (after a restore, once it is read)

proc ensureO(state: var AppState) =
  ## A project whose survey is read has X records and no O file (a survey kept before, an
  ## import cut short, a survey made from the project's survey files) or had its X file updated
  ## from its original (`remakeO`: the O file made is made again, never older than its X): the
  ## O file is made, as an import makes it. X files whose O file could not be made this session
  ## (`oFailed`) are not tried again: the failure was said.
  template p: untyped = state.project
  let force = state.remakeO
  state.remakeO = false
  if p.dir.len == 0 or p.readOnly or p.survey != srLoaded or state.autoJob != NoJob or
      state.autoAwaits.len > 0 or state.madeWaits.len > 0 or state.importing or
      p.unused.len > 0:
    return # (a project with files it is to drop at its next save is left as it is)
  var plan = AutoOPlan(options: p.doc.options, projectDir: p.dir)
  var hasO = false
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile:
      if l.holdsO:
        if state.isMadeO(l):
          plan.previous = l.name
          hasO = hasO or not force
        else: hasO = true
      elif l.xRuns > 0:
        plan.sources.add l.path
        plan.names.add l.path.extractFilename
        plan.geometries.add l.relations
        plan.identity.add state.xIdentity(l) & '\n'
  if hasO or plan.sources.len == 0 or plan.identity in state.oFailed: return
  var name = plan.sources[0].splitFile.name & OFileExt
  if name == plan.sources[0].extractFilename:
    name = plan.sources[0].splitFile.name & ".o" & OFileExt
  plan.staging = p.dir.madeIn / name
  state.makeO(plan)

proc takeRestored(state: var AppState; m: sink Msg) =
  ## The project's survey made from `survey.bin`: every open file not
  ## matched yet is matched to it.
  template p: untyped = state.project
  template news: untyped = m.news
  if m.job != p.surveyJob or news.dir != p.dir: return
  p.surveyJob = NoJob
  inc p.revision
  if news.surveyFailure.len > 0 or news.geometry.isNil:
    if p.doc.hasSurvey and not p.readOnly and not p.rebuilding:
      # survey.bin is rejected (damaged, cut short, of a newer format), but
      # the copies are in the project: it is made again from them.
      p.rebuilding = true
      p.layersAfterKeep = true
      var files: seq[JoinFile] = @[]
      for c in p.doc.survey:
        files.add JoinFile(path: p.dir.partOf(c.copy), kind: c.kind, role: c.role)
      state.log.add(sevWarning, "project", "The survey kept in the project " & p.doc.name &
        " could not be read (" & news.surveyFailure & "): it is made again from the copies " &
        "of the survey files in the project.")
      state.keepSurvey(files)
      return
    p.rebuilding = false
    p.survey = srFailed
    p.surveyNote = news.surveyFailure
    state.log.add(sevError, "project", "The survey kept in the project " & p.doc.name &
      " could not be read: " & news.surveyFailure & ". Import the survey again.")
    state.drainProjectMoves()
    state.keepWaitingO()
    return
  p.rebuilding = false
  let updated = not p.geometry.isNil
  state.adoptSurveyGeometry(move news.geometry, move news.survey)
  p.survey = srLoaded
  p.restoreMs = news.restoreMs
  p.unused = news.unused # a project saved when several files of a kind were allowed
  for copy in p.unused:
    state.log.add(sevWarning, "project", copy.extractFilename & " is no longer used and " &
      "will not be kept when the project is next saved: another file holds its kind of record.")
  state.log.add(sevInfo, "project", "The project's survey is ready (" &
    $p.joinSurvey.stations[prSource] & " sources, " & $p.joinSurvey.stations[prReceiver] &
    " receivers, " & $p.joinSurvey.xRelations & " X records, " & $p.joinSurvey.oRelations &
    " O records), made from what the " &
    "project keeps in " & formatFloat(p.restoreMs, ffDecimal, 1) & " ms: no survey file was read.")
  for s in state.sessions:
    if not s.gathered and (updated or state.joinedOf(s.id) < 0) and s.id notin p.queue:
      p.queue.add s.id
  state.keepWaitingO()
  state.ensureO()

proc takeProject(state: var AppState; m: sink Msg) =
  case m.news.kind
  of pnOpened: state.takeOpened(move m)
  of pnKept: state.takeKept(move m)
  of pnSurvey: state.takeRestored(move m)
  of pnLooked:
    template p: untyped = state.project
    if m.job == p.lookJob and m.news.dir == p.dir:
      p.lookJob = NoJob
      p.folders = move m.news.folders
      inc p.revision
  of pnImporting:
    template p: untyped = state.project
    if m.job == p.surveyJob and m.news.dir == p.dir and p.doc.hasImport and not p.readOnly:
      # what the originals were when the copy began: the document keeps it,
      # for an open that finds the copy cut short
      for i, f in m.news.identities:
        if i < p.doc.importing.len and p.doc.importing[i].original.path == f.original.path and
            p.doc.importing[i].original.absolute == f.original.absolute:
          p.doc.importing[i] = f
      state.projectChanged()
  of pnOriginals:
    template p: untyped = state.project
    if m.job == p.originalsJob and m.news.dir == p.dir:
      p.originalsJob = NoJob
      p.originals = move m.news.originals
      # An original whose time moved but whose content is the copy's: the new
      # time is recorded, so that no later open reads it whole again.
      for i, o in p.originals:
        if i < p.doc.survey.len and not p.readOnly:
          if o.confirmed and p.doc.survey[i].modified != o.modified:
            p.doc.survey[i].modified = o.modified
            state.projectChanged()
          elif o.readChanged and p.doc.survey[i].changedModified != o.modified:
            # found changed by reading it whole: not read again until it moves
            p.doc.survey[i].changedModified = o.modified
            state.projectChanged()
      inc p.revision
      state.sayOriginals()

proc endProjectWork(state: var AppState; job: JobInfo): bool =
  ## A project's job that ended without posting (failed or cancelled):
  ## said, and forgotten.
  template p: untyped = state.project
  result = true
  if job.id == p.job:
    p.job = NoJob
    if job.state == jsFailed:
      state.log.add(sevError, "project", "Cannot open the project " & p.jobDir & ": " &
        job.error & ".")
  elif job.id == p.surveyJob:
    p.surveyJob = NoJob
    if job.state in {jsFailed, jsCancelled}:
      p.survey = if job.state == jsFailed: srFailed else: srNone
      p.surveyNote = job.error
      inc p.revision
      if job.state == jsFailed:
        state.log.add(sevError, "project", "The project's survey: " & job.error & ".")
        state.drainProjectMoves()
    state.keepWaitingO()
  elif job.id == p.lookJob: p.lookJob = NoJob
  elif job.id == p.originalsJob:
    p.originalsJob = NoJob
    if job.state == jsFailed:
      state.log.add(sevWarning, "project", "The survey's original files could not be looked " &
        "at: " & job.error & ".")
  else: result = false

proc startAutoJoin(state: var AppState; i: int) =
  ## Matches open file `sessions[i]` to the project's survey, as the import
  ## does, from the geometry made already (`planWork`): no window, no survey
  ## file read.
  template p: untyped = state.project
  let s = state.sessions[i]
  var files: seq[JoinFile] = @[]
  for c in p.doc.survey: files.add JoinFile(path: p.dir.partOf(c.copy), kind: c.kind, role: c.role)
  let job = state.jobs.submit(JobSpec(title: "Match " & s.name & " to the project's survey",
    lane: jlInteractive, reads: @[s.path]), planWork(s.filePtr, s.id, addr p.geometry[],
    p.joinSurvey.files, p.doc.notes, p.doc.options, state.inbox.poster))
  state.joining = Joining(job: job, step: jpReading, session: s.id, path: s.path, name: s.name,
    files: files, options: p.doc.options, units: p.doc.units, geometry: p.geometry,
    survey: p.joinSurvey, auto: true, by: coWindow)

proc queueOpenMoves(state: var AppState) =
  ## Has every open file take the project's station moves. A project whose
  ## survey can still be matched is joined again, so the survey is applied
  ## and the moves win after it; a file with no survey, or one whose survey
  ## failed to be restored, gets a job of its own. A file whose join is
  ## still reading is left: that join reads the list when it applies.
  let moves = state.stationMoves
  let matchable = state.surveyMatchable
  for s in state.sessions:
    if s.isSignature or s.noSeismic or s.gathered: continue # (a gather is no file)
    # (a move job under way has not posted its bases yet: it is not "nothing to take back")
    let underWay = (state.movesJob != NoJob and state.movesSession == s.id) or
      (state.joining.job != NoJob and state.joining.session == s.id and
        state.joining.step == jpJoining)
    if moves.len == 0 and state.moveBasesOf(s.id).len == 0 and not underWay: continue
    if matchable:
      if state.joining.job != NoJob and state.joining.session == s.id and
          state.joining.step == jpReading: continue
      state.moveQueue.keepItIf(it != s.id)
      if s.id notin state.project.queue: state.project.queue.add s.id
    else:
      state.enqueueMoves(s.id)

proc followMoves(state: var AppState; docChanged: bool) =
  if docChanged and state.project.dir.len > 0 and not state.project.readOnly:
    state.projectChanged()
  elif docChanged and state.project.dir.len > 0 and state.project.readOnly:
    state.log.add(sevWarning, "project", "The project is read-only: the station moves are for " &
      "this run only.")
  inc state.project.revision
  state.queueOpenMoves()

proc applyMoveEdit(state: var AppState; origin: CommandOrigin;
    edit: proc(value: var StationMoves): KeptFit): EditKept =
  ## Applies `edit` to the moves in effect, and again to the document when
  ## `stores`. The document is never assigned the list in effect.
  let live0 = state.stationMoves
  let kept0 = state.project.doc.stationMoves
  let on0 = state.moveOverlay.on
  result = state.editOverlay(origin, knKeep, state.moveOverlay, state.project.doc.stationMoves,
    edit)
  if result.fit != kfSame: state.followMoves(result.stored)
  if origin == coWindow and result.fit != kfSame:
    state.pushKept(KeptStep(kind: kuMoves, agentEntry: result.agentEntry,
      touchedKept: result.stored, moveLive0: live0, moveLive1: state.stationMoves,
      moveKept0: kept0, moveKept1: state.project.doc.stationMoves, moveOn0: on0,
      moveOn1: state.moveOverlay.on))

proc setStationMoves*(state: var AppState; moves: StationMoves; origin: CommandOrigin) =
  ## Replaces the station moves with `moves` (the list the caller means to keep,
  ## not a copy of what is in effect) and has every open file take them.
  ## What a save writes changes only when `stores`. Never reads a file on this thread.
  assertUiThread()
  discard state.applyMoveEdit(origin, proc(value: var StationMoves): KeptFit =
    if value == moves: return kfSame
    value = moves
    kfApplied)

proc noteScales(state: var AppState) =
  ## While the amplitude is read in physical units: one Messages line for the shown record,
  ## when a file is shown, or the sensors change, or the choice is made: how many of its
  ## traces convert, how many lack a descale in the file, how many lack a sensor. Looks at
  ## the main panel's newest tile that carries the file's scales; reads no file.
  if state.settings.amplitudeIn != aiPhysical:
    state.scalesNoted = ""
    return
  let k = state.findPanel(MainPanel)
  if k < 0 or state.tiles[k].len == 0: return
  let shown = state.shownFile(k)
  if shown < 0: return
  let stamp = (state.sessions[shown].path, state.panels[k].revision, state.project.revision)
  if stamp == state.scalesStamp: return
  state.scalesStamp = stamp
  var at = -1
  for i in countdown(state.tiles[k].high, 0):
    if state.tiles[k][i].scales.len > 0 and
        state.tiles[k][i].scales.len == state.tiles[k][i].keys.len:
      at = i
      break
  if at < 0: return
  var key = state.sessions[shown].path & "|"
  for r in state.sensors: key.add $r.component & ":" & $r.value & $r.unit & ";"
  if key == state.scalesNoted: return
  state.scalesNoted = key
  let plan = initCalibrationPlan(state.sensors.calibrationOf)
  var typed, fromFile, volts, noVolts, noSensor, other, conflicts = 0
  for i, keys in state.tiles[k][at].keys:
    let r = scaleSample(plan, keys, state.tiles[k][at].scales[i], 1.0, aiPhysical)
    case r.kind
    of skValue:
      if r.unit == auVolt: inc volts
      elif r.source == ssFile: inc fromFile
      else: inc typed
      if r.conflict: inc conflicts
    of skNoVolts: inc noVolts
    of skNoSensor: inc noSensor
    of skCounts, skNotFitting, skKept: inc other
  state.log.add(sevInfo, "project", "Physical units, " & state.sessions[shown].name & ": " &
    $(typed + fromFile + volts) & " of " & $state.tiles[k][at].keys.len &
    " traces shown convert, " & $typed & " with the typed sensor, " & $fromFile &
    " with the file's own sensitivity, " &
    (if volts > 0: $volts & " in volts only (auxiliary), " else: "") &
    $noVolts & " lack a descale in the file, " & $noSensor & " lack a sensor for their " &
    "component" & (if other > 0: ", " & $other & " are left as recorded" else: "") &
    (if conflicts > 0: "; " & $conflicts & " differ from the file's headers" else: "") & ".")

proc followMoves(state: var AppState) =
  ## The next open file takes the project's station moves, once no import and
  ## no other move job runs. A file a project survey can still match is left
  ## on that queue instead.
  if state.movesJob != NoJob or state.importing or state.leapJob != NoJob: return
  while state.moveQueue.len > 0:
    let id = state.moveQueue[0]
    state.moveQueue.delete(0)
    let i = state.findSession(id)
    if i < 0: continue
    let s = state.sessions[i]
    if s.isSignature or s.noSeismic or s.gathered: continue
    if state.surveyMatchable:
      if id notin state.project.queue: state.project.queue.add id
      continue
    let moves = state.stationMoves
    let bases = state.moveBasesOf(id)
    if moves.len == 0 and bases.len == 0: continue
    state.pauseMoveReaders(s.path)
    state.movesSession = id
    state.movesDone = false
    state.movesChanged = 0
    state.movesJob = state.jobs.submit(JobSpec(title: "Apply station moves for " & s.name,
      lane: jlInteractive, exclusive: @[s.path]), movesApplyWork(s.filePtr, s.path, s.id, moves,
      bases, state.jobs.holdRelease, state.inbox.poster))
    return

proc followProject(state: var AppState) =
  ## After every command and drained inbox: the next file opened in the
  ## project is matched to its survey, once no import runs and no station-move
  ## job holds a file.
  template p: untyped = state.project
  if p.dir.len == 0 or p.geometry.isNil or state.importing or state.movesJob != NoJob or
      state.leapJob != NoJob: return
  while p.queue.len > 0:
    let id = p.queue[0]
    p.queue.delete(0)
    let i = state.findSession(id)
    if i >= 0 and not state.sessions[i].noSeismic and not state.sessions[i].gathered:
      # (auxiliary traces are never matched, and a gather is no file)
      state.startAutoJoin(i)
      return

proc newProject(state: var AppState; cmd: Command) =
  ## `ckNewProject`: the folder made, with its document, and opened; the
  ## session's files stay open and are its own.
  if cmd.projectPath.len == 0:
    state.ignore(cmd, "no folder was named for the project")
    return
  let dir = canonical(cmd.projectPath)
  let name = if cmd.projectName.strip.len > 0: cmd.projectName.strip else: dir.untitled
  let why = projectNameProblem(name)
  if why.len > 0:
    state.ignore(cmd, "the project's name cannot be \"" & name & "\": " & why)
    return
  var data: seq[string] = @[]
  for d in cmd.dataFolders:
    if d.len > 0 and canonical(d) notin data: data.add canonical(d)
  if data.len == 0 and state.files.folder.len > 0: data.add state.files.folder
  for d in data:
    if dir.isInside(d):
      state.log.add(sevWarning, "project", "A project cannot be made inside its data folder " &
        d & ": data folders are never written to. Choose another place.")
      return
  let np = NewProject(name: name, data: data,
    presets: state.kept.displayPresets, takePresets: cmd.takePresets,
    processing: state.settings.plot.processing, takeProcessing: true)
  state.openProject(dir, cmd.origin, make = true, np = np, useSurvey = cmd.useSurvey)

proc projectFolder(state: var AppState; cmd: Command) =
  ## `ckProjectFolder`: a data folder added, removed or re-pointed.
  template p: untyped = state.project
  if p.dir.len == 0:
    state.ignore(cmd, "no project is open")
    return
  if state.refuseBelowKeep(cmd): return
  if p.readOnly:
    state.ignore(cmd, "the project is open read-only (" & p.whyReadOnly & ")")
    return
  let path = if cmd.folderPath.len > 0: canonical(cmd.folderPath) else: ""
  case cmd.folderAction
  of faAdd:
    var why = ""
    if path.len == 0: why = "no folder was named"
    elif p.dir.isInside(path) or path.isInside(p.dir):
      why = "a project's data folder cannot hold the project, nor be inside it"
    elif p.folders.anyIt(it.path == path) or p.doc.data.anyIt(it.absolute == path):
      why = path & " is a data folder of the project already"
    elif p.doc.data.len >= MaxProjectData:
      why = "a project has at most " & $MaxProjectData & " data folders"
    if why.len > 0:
      state.ignore(cmd, why)
      return
    p.doc.data.add placeOf(p.dir, path)
    state.log.add(sevInfo, "project", path & " is a data folder of the project " & p.doc.name &
      " now.")
  of faRemove:
    var at = -1
    for i, d in p.doc.data:
      if d.absolute == path or (i < p.folders.len and p.folders[i].path == path): at = i
    if at < 0:
      state.ignore(cmd, path & " is not a data folder of the project")
      return
    p.doc.data.delete(at)
    if at < p.folders.len: p.folders.delete(at)
    state.log.add(sevInfo, "project", path & " is no longer a data folder of the project " &
      p.doc.name & " (nothing in it was changed).")
  of faLocate:
    var at = -1
    for i, d in p.doc.data:
      if d.absolute == cmd.folderWas or d.path == cmd.folderWas or d.displayName == cmd.folderWas:
        at = i
    if at < 0 or path.len == 0:
      state.ignore(cmd, "the project has no data folder " & cmd.folderWas)
      return
    if p.dir.isInside(path) or path.isInside(p.dir):
      state.ignore(cmd, "a project's data folder cannot hold the project, nor be inside it")
      return
    let old = p.doc.data[at].absolute
    p.doc.data[at] = placeOf(p.dir, path)
    var moved = 0
    if old.len > 0:
      for i, d in p.doc.data.mpairs:
        if i != at and (i >= p.folders.len or p.folders[i].state != psFound) and
            d.absolute.isInside(old.parentDir):
          d = placeOf(p.dir, d.moved(old.parentDir, path.parentDir).absolute)
          inc moved
    state.log.add(sevInfo, "project", p.doc.data[at].displayName & " is at " & path & " now" &
      (if moved > 0: "; " & $moved & " more data " & (if moved == 1: "folder that was" else:
        "folders that were") & " beside it " & (if moved == 1: "is" else: "are") &
        " looked for beside it there" else: "") & ".")
  state.projectChanged()
  state.lookAgain()

const ReadOnlyCrs = "The project is read-only: its coordinate system is not changed."

const CrsLockedWords* = "The project's coordinate system cannot be changed while the " &
  "project has a survey: remove the survey files to change it."
  ## What a change of the project's system is told once a survey is imported.

func crsLocked(state: AppState): bool =
  ## Whether the project's coordinate system is locked: a project is open and has a survey.
  state.inProject and state.project.doc.hasSurvey

func clearSurveyRefusal*(state: AppState; origin: CommandOrigin): string =
  ## Why the survey cannot be cleared now; "" when it can. A read-only project that
  ## keeps the survey cannot. An agent below the level clear needs cannot: keep while
  ## the project keeps it, otherwise change. A window is not held to a level. `clear
  ## survey` refuses with these words, and the locked survey-file sentence uses them.
  let kept = state.inProject and
    (state.project.doc.hasSurvey or state.project.doc.hasImport)
  if kept and state.project.readOnly:
    return "the project is open read-only (" & state.project.whyReadOnly & ")"
  if origin != coWindow:
    let need =
      if kept: alKeep
      else: alChange
    if state.agentLevel < need:
      return "\"" & $ckClearSurvey & "\" needs " & agentLevelWord(need) &
        "; this run is at " & agentLevelWord(state.agentLevel) &
        ". The user raises it in Settings > Agent."
  ""

func fileCrsLockedWords(state: AppState; name: string; origin: CommandOrigin): string =
  ## What is said when the source system of survey file `name` cannot be changed: the
  ## survey is loaded. The clear steps, when the survey can be cleared now; otherwise
  ## the reason `clear survey` would give (`clearSurveyRefusal`).
  let why = state.clearSurveyRefusal(origin)
  if why.len == 0:
    "The coordinate system of " & name & " cannot be changed while the survey is loaded: " &
      "clear the survey (Project > Clear survey), choose the system, then load the survey " &
      "files again."
  else:
    "The coordinate system of " & name & " cannot be changed while the survey is loaded. " & why

proc refuseCrs(state: var AppState; code, why: string) =
  state.log.add(sevWarning, "project", "The coordinate system \"" & code.shownCode &
    "\" was not set: " & why & ".")

# --------------------------------------------------- pictures under the map --

proc underlayPaths(state: AppState; e: UnderlayEntry): seq[string] =
  ## Where `e` is looked for: the project's candidates, or the path it was added with.
  if state.inProject:
    result = candidates(ProjectPath(path: e.path, absolute: e.absolute), state.project.dir)
  if result.len == 0 and e.key.len > 0: result = @[e.key]

proc shownUnderlayBounds(state: AppState): Bounds =
  ## The box of the underlays drawn now. Empty (`Bounds`' default: nothing in it) when the
  ## Underlays group is hidden, or none is drawn. Passed to the map's limits so an underlay
  ## larger than the survey can be reached. An empty box adds nothing (`followed`).
  result = Bounds()
  if mgUnderlays in state.settings.map.hiddenGroups: return
  for r in state.underlays:
    if r.isDrawn:
      let b = r.placement.bounds
      if b.west <= b.east and b.south <= b.north:
        result.incl(b.west, b.south)
        result.incl(b.east, b.north)

proc followMap(state: var AppState) =
  ## The map's limits follow the survey and the underlays that are drawn.
  state.map.followed(state.survey, state.shownUnderlayBounds)

proc dropUnderlays(state: var AppState) =
  ## The pictures under the map are taken off, and their open jobs stopped.
  for r in state.underlays.mitems:
    if r.job != NoJob:
      discard state.jobs.cancel(r.job)
      r.job = NoJob
  state.underlays.setLen 0

proc startUnderlay(state: var AppState; i: int) =
  ## Starts the job that opens row `i`, in the map's system; an open still under way for it
  ## is stopped (its answer would be stale).
  template r: untyped = state.underlays[i]
  if r.job != NoJob: discard state.jobs.cancel(r.job)
  let chosen = if r.entry.crs.isSome: some(r.entry.crs.get.def) else: none(CrsDef)
  let paths = state.underlayPaths(r.entry)
  r.status = usOpening
  r.sentence = ""
  r.job = state.jobs.submit(JobSpec(title: "Read " & r.entry.key.extractFilename,
    lane: jlInteractive, reads: paths), underlayOpenWork(r.id, paths, r.entry.identified,
    r.entry.size, r.entry.modified, r.entry.quick, state.mapCrs.get(CrsDef()), chosen,
    state.inbox.poster))

proc loadProjectUnderlays(state: var AppState) =
  ## The open project's underlays become the map's: what was there is dropped, and each kept
  ## picture is opened on a job (off this thread).
  state.dropUnderlays()
  if not state.inProject: return
  for e in state.project.doc.underlays:
    inc state.underlayNext
    state.underlays.add UnderlayRow(id: state.underlayNext, entry: e, kept: e)
  for i in 0 ..< state.underlays.len: state.startUnderlay(i)
  state.followMap()

proc writeUnderlays(state: var AppState; next: seq[UnderlayEntry]) =
  ## `next` is what the project keeps, already decided: the kept rows in the order they
  ## appear. A read-only project, and a run with none, writes nothing.
  if not state.inProject or state.project.readOnly: return
  if next == state.project.doc.underlays: return
  state.project.doc.underlays = next
  state.projectChanged()

proc keptPatched(state: AppState; kept: UnderlayEntry; was: string): seq[UnderlayEntry] =
  ## The project's list with the entry `was` named replaced by `kept` (what an open of
  ## that file learnt). No row is added or dropped.
  result = state.project.doc.underlays
  let k = result.find(was)
  if k >= 0: result[k] = kept

proc reopenUnderlays(state: var AppState) =
  ## The map's system changed: every picture is placed again.
  for i in 0 ..< state.underlays.len: state.startUnderlay(i)

proc agentMayChange(a: UnderlayActionKind): bool =
  ## What an agent may do to a picture the user added, when no project keeps it: show or
  ## hide it, set its opacity.
  a in {uaShow, uaOpacity}

func storesKept(fromAgent, agentKeeps, own, sessionOnly, known: bool;
    kind: UnderlayActionKind): bool =
  ## Whether this command writes what the project keeps of the row. An agent's fade or
  ## hide never does. A row the project does not keep is not written.
  if kind == uaAdd: return not fromAgent or agentKeeps
  if not known or sessionOnly: return false
  if not fromAgent: return true
  if not agentKeeps or kind in {uaShow, uaOpacity}: return false
  if kind in {uaRemove, uaMoveUp, uaMoveDown, uaFind}: return true
  own

proc copyKept(row: var UnderlayRow; kind: UnderlayActionKind) =
  ## Copies onto `kept` only the fields this command stores. Show and opacity are copied
  ## only when the caller has already decided the command writes them.
  case kind
  of uaShow: row.kept.shown = row.entry.shown
  of uaOpacity: row.kept.opacity = row.entry.opacity
  of uaSystem, uaClearSystem:
    row.kept.crs = row.entry.crs
    row.kept.crsLater = row.entry.crsLater
  of uaFind:
    row.kept.path = row.entry.path
    row.kept.absolute = row.entry.absolute
    row.kept.identified = row.entry.identified
    row.kept.size = row.entry.size
    row.kept.modified = row.entry.modified
    row.kept.quick = row.entry.quick
  of uaAdd, uaRemove, uaMoveUp, uaMoveDown: discard

proc underlayCommand(state: var AppState; cmd: Command) =
  ## `ckUnderlay`: the list of underlays changed by `apply` (which says in a sentence why it
  ## cannot), then the ones that need it opened on a job. Below keep an agent cannot change
  ## an underlay the project keeps: the command is refused and nothing changes. An agent's
  ## add below keep is for the session, and so is a change of that row. At keep an agent's
  ## fade or hide lasts the session; its add, move, remove and Find are kept. A writable
  ## project's kept list is those rows, in the order they appear (a session-only row sits in
  ## the session list and is not in the kept list). An agent may not choose the system of an
  ## underlay the user added, nor remove, move or find one when no project keeps it.
  let fromAgent = not cmd.origin.keeps
  let writable = state.inProject and not state.project.readOnly
  let agentKeeps = fromAgent and stores(cmd.origin, knKeep, state.agentLevel) and writable
  let key = cmd.underlayFile
  let at = state.underlays.find(key)
  let sessionOnly = at >= 0 and state.underlays[at].sessionOnly
  let own = sessionOnly or (at >= 0 and state.underlays[at].entry.byAgent)
  let keptByProject = state.inProject and at >= 0 and not sessionOnly
  if fromAgent and keptByProject and cmd.underlayDo != uaAdd and state.refuseBelowKeep(cmd):
    return
  var a = UnderlayAction(kind: cmd.underlayDo)
  var why = ""
  case cmd.underlayDo
  of uaAdd:
    if key.len == 0 or not key.isAbsolute: why = "an underlay is named by its absolute path"
    else:
      let placed = if state.inProject: placeOf(state.project.dir, key)
                   else: ProjectPath(absolute: key)
      a.entry = initUnderlayEntry(placed.path, if placed.absolute.len >
          0: placed.absolute else: key)
      a.entry.byAgent = fromAgent
    if why.len == 0 and cmd.underlayCode.strip.len > 0:
      why = crsCodeProblem(cmd.underlayCode)
      if why.len == 0:
        a.entry.crs = some(SourceCrs(def: CrsDef(code: normalCode(cmd.underlayCode)),
          origin: coUser))
  of uaRemove, uaMoveUp, uaMoveDown, uaClearSystem: a.file = key
  of uaShow:
    a.showFile = key
    a.shown = cmd.underlayShown
  of uaOpacity:
    a.opacityFile = key
    a.opacity = cmd.underlayOpacity
  of uaSystem:
    a.systemFile = key
    why = crsCodeProblem(cmd.underlayCode)
    if why.len == 0: a.def = CrsDef(code: normalCode(cmd.underlayCode))
  of uaFind:
    if key.len == 0: why = "an underlay needs a file"
    elif cmd.underlayFound.len == 0 or not cmd.underlayFound.isAbsolute:
      why = "the file found is named by its absolute path"
    elif at < 0: why = "no underlay " & key & " is under the map"
    else:
      let placed = if state.inProject: placeOf(state.project.dir, cmd.underlayFound)
                   else: ProjectPath(absolute: cmd.underlayFound)
      a.findFile = key
      a.foundPath = placed.path
      a.foundAbsolute = if placed.absolute.len > 0: placed.absolute else: cmd.underlayFound
  if why.len == 0 and fromAgent and at >= 0 and not own and not cmd.underlayDo.agentMayChange:
    let keptOrder = keptByProject and agentKeeps and
      cmd.underlayDo in {uaRemove, uaMoveUp, uaMoveDown, uaFind}
    if not keptOrder:
      why = case cmd.underlayDo
        of uaAdd: key & " is under the map already"
        of uaSystem, uaClearSystem:
          key & " was added by the user: an agent does not set its coordinate system"
        else: key & " was added by the user: an agent can only show or hide it and set " &
          "its opacity"
  let writeKept = why.len == 0 and storesKept(fromAgent, agentKeeps, own, sessionOnly,
    at >= 0, cmd.underlayDo)
  if why.len == 0:
    var list: seq[UnderlayEntry] = @[]
    for r in state.underlays: list.add r.entry
    why = list.apply(a)
    if why.len == 0:
      for r in state.underlays: # a picture taken away stops its open
        if r.job != NoJob and list.find(r.entry.key) < 0: discard state.jobs.cancel(r.job)
      var rows: seq[UnderlayRow] = @[]
      for e in list:
        var old = state.underlays.find(e.key)
        if old < 0 and cmd.underlayDo == uaFind: old = state.underlays.find(key)
        if old >= 0:
          var r = move state.underlays[old]
          r.entry = e
          let named = case cmd.underlayDo
            of uaFind: e.key == a.foundAbsolute
            of uaAdd: false
            else: e.key == key
          if writeKept and not r.sessionOnly and named: r.copyKept(cmd.underlayDo)
          rows.add move(r)
        else:
          inc state.underlayNext
          rows.add UnderlayRow(id: state.underlayNext, entry: e, kept: e,
            sessionOnly: fromAgent and not agentKeeps)
      state.underlays = move rows
      if cmd.underlayDo in {uaAdd, uaSystem, uaClearSystem, uaFind}:
        let openKey = case cmd.underlayDo
          of uaAdd: a.entry.key
          of uaFind: a.foundAbsolute
          else: key
        state.startUnderlay(state.underlays.find(openKey))
      if writeKept and writable:
        var next: seq[UnderlayEntry] = @[]
        for r in state.underlays:
          if not r.sessionOnly: next.add r.kept
        state.writeUnderlays(next)
      state.followMap()
  if why.len > 0: state.ignore(cmd, why)

proc takeUnderlay(state: var AppState; m: Msg) =
  ## What the open job of a picture found. An answer from an open that was replaced, or for a
  ## picture taken away, is dropped.
  let id = if m.kind == mkUnderlayOpened: m.underlayId else: m.failedId
  var i = -1
  for k, r in state.underlays:
    if r.id == id: i = k
  if i >= 0 and state.underlays[i].job == m.job:
    template r: untyped = state.underlays[i]
    r.job = NoJob
    if m.kind == mkUnderlayFailed:
      r.info = m.failedInfo
      r.status = if m.underlayMissing: usMissing else: usRefused
      r.sentence = m.failedInfo.problem
    else:
      r.info = m.underlayInfo
      r.placement = m.underlayPlace
      if m.underlayPlace.kind == pkRefused:
        r.status = usRefused
        r.sentence = m.underlayPlace.problem
      else:
        let opened = m.underlayInfo.path
        let keptKey = r.kept.key
        let keepsThis = not r.sessionOnly
        var dirty = false
        if opened.len > 0 and opened != r.entry.absolute and
            normalizedPath(opened) != normalizedPath(r.entry.absolute):
          let placed = if state.inProject: placeOf(state.project.dir, opened)
                       else: ProjectPath(absolute: opened)
          r.entry.path = placed.path
          r.entry.absolute = if placed.absolute.len > 0: placed.absolute else: opened
          if keepsThis:
            r.kept.path = r.entry.path
            r.kept.absolute = r.entry.absolute
            dirty = true
        if m.underlayHasQuick and (not r.entry.identified or r.entry.size != m.underlayInfo.size or
            r.entry.modified != m.underlayInfo.modified or r.entry.quick != m.underlayQuick):
          r.entry.identified = true
          r.entry.size = m.underlayInfo.size
          r.entry.modified = m.underlayInfo.modified
          r.entry.quick = m.underlayQuick
          if keepsThis:
            r.kept.identified = true
            r.kept.size = r.entry.size
            r.kept.modified = r.entry.modified
            r.kept.quick = r.entry.quick
            dirty = true
        elif not m.underlayHasQuick and keepsThis and r.entry.identified and
            (r.entry.size != m.underlayInfo.size or r.entry.modified != m.underlayInfo.modified):
          r.entry.size = m.underlayInfo.size
          r.entry.modified = m.underlayInfo.modified
          r.kept.size = r.entry.size
          r.kept.modified = r.entry.modified
          dirty = true
        let changed = m.underlayChanged and not r.sessionOnly
        r.status = if changed: usChanged else: usShown
        if changed:
          let name = if r.info.name.len > 0: r.info.name
                     else: extractFilename(if r.entry.absolute.len > 0: r.entry.absolute
                       else: r.entry.path)
          r.sentence = changedSinceAdded(name)
        else: r.sentence = ""
        if dirty: state.writeUnderlays(state.keptPatched(r.kept, keptKey))
    state.followMap()

proc noteUnderlayStalls(state: var AppState) =
  ## An open that has not reported for StallAfter is stalled, as a file open is: the row
  ## says so, and says opening again once the drive answers. No file is touched here.
  let now = fs.now()
  for r in state.underlays.mitems:
    if r.job == NoJob or r.status notin {usOpening, usStalled}: continue
    let info = state.jobs.info(r.job)
    if info.isNone: continue
    if info.get.notAnsweringFor(now) > initDuration():
      r.status = usStalled
      r.sentence = ""
    elif r.status == usStalled:
      r.status = usOpening

proc underlayJobEnded(state: var AppState; id: JobId; cancelled = true) =
  ## A job ended without an answer (cancelled, failed, or done with nothing posted, or taken
  ## off the list while it waited): the underlay it was opening is refused, in words, so it
  ## does not stay "opening". `cancelled` (a cancel, or a queued job taken off the list) says
  ## "the open was cancelled"; otherwise the open ended without a result. A stalled open is
  ## the same job.
  for r in state.underlays.mitems:
    if r.job == id and r.status in {usOpening, usStalled}:
      r.job = NoJob
      r.status = usRefused
      r.sentence = if cancelled: "the open was cancelled"
                   else: "the open ended without a result"

proc projectCrs(state: var AppState; cmd: Command) =
  ## `ckProjectCrs`: the project's coordinate system (the run's, with no project open) set
  ## from a code (looked up on a job: `crsCheckWork`, taken in by `takeCrs`), or taken away.
  ## A read-only project is for viewing: nothing is changed. Nor is a project's system while
  ## the project has a survey (set or taken away alike; the lock starts when the survey is
  ## in, so a system asked for before it is not refused). Taking the system away makes a
  ## look-up still to be answered stale, whether or not a system is set.
  template p: untyped = state.project
  if state.inProject and p.readOnly:
    state.log.add(sevWarning, "project", ReadOnlyCrs)
  elif state.refuseBelowKeep(cmd): discard
  elif state.crsLocked:
    state.log.add(sevWarning, "project", CrsLockedWords)
  elif cmd.crsCode.strip.len > 0:
    let why = crsCodeProblem(cmd.crsCode)
    if why.len > 0: state.refuseCrs(cmd.crsCode, why)
    else:
      inc state.crsSerial
      state.crsProjectAsk = state.crsSerial
      discard state.jobs.submit(JobSpec(title: "Look up " & cmd.crsCode.strip,
        lane: jlInteractive), crsCheckWork(cmd.crsCode, cfProject, "", state.crsSerial,
        state.inbox.poster))
  else:
    let was = state.mapCrs.isSome
    state.voidCrsAsks()
    if not was: state.ignore(cmd, "no coordinate system is set")
    else:
      if state.inProject:
        p.doc.crs = none(CrsDef)
        p.doc.crsLater = @[]
        state.projectChanged()
      state.log.add(sevInfo, "project", (if state.inProject: "The project's coordinate system"
        else: "The coordinate system for this run") & " is taken away.")
      state.reopenUnderlays()

proc chooseCrs(state: var AppState; cmd: Command) =
  ## `ckChooseCrs`: a survey file's system chosen from a code (looked up on a job), or taken
  ## back (an answer still to come is stale). Once that file is loaded, a change or a
  ## clearing is refused and changes nothing.
  let c = cmd.crsChoice
  if c.path.len == 0: state.ignore(cmd, "it names no survey file")
  elif state.surveyLoaded(c.path):
    state.log.add(sevWarning, "project",
      state.fileCrsLockedWords(c.path.extractFilename, cmd.origin))
  elif not c.byHand:
    state.crsChoices.forget(c.path)
    state.crsFileAsks.del(c.path)
    state.crsChoiceStores.del(c.path)
    if stores(cmd.origin, knKeep, state.agentLevel): state.dropChosenOnCopy(c.path)
  elif c.code.strip.len == 0: state.ignore(cmd, "it names no system")
  else:
    let why = crsCodeProblem(c.code)
    if why.len > 0:
      state.log.add(sevWarning, "project", "The coordinate system \"" & c.code.shownCode &
        "\" was not chosen for " & c.path.extractFilename & ": " & why & ".")
    else:
      inc state.crsSerial
      if state.crsFileAsks.len > 8 * MaxCrsChoices:
        state.log.add(sevWarning, "project", $state.crsFileAsks.len & " coordinate system " &
          "look-ups for survey files were still waiting and are dropped (at most " &
          $(8 * MaxCrsChoices) & " wait at once): choose again for any file that shows no system.")
        state.crsFileAsks.clear()
      state.crsFileAsks[c.path] = (state.crsSerial,
        stores(cmd.origin, knKeep, state.agentLevel), cmd.origin)
      discard state.jobs.submit(JobSpec(title: "Look up " & c.code.strip, lane: jlInteractive),
        crsCheckWork(c.code, cfFile, c.path, state.crsSerial, state.inbox.poster))

proc takeCrs(state: var AppState; m: Msg) =
  ## A system the job looked up: set as the project's (kept in the project; the run's with no
  ## project open) or kept as a survey file's; or why it was not. An answer that is not the
  ## latest ask for its target is dropped. One that arrives after that survey file is loaded
  ## is refused and stores nothing, as a change asked then is.
  template p: untyped = state.project
  let words = m.crsDef.name & " (" & m.crsDef.code & ")"
  case m.crsFor
  of cfFile:
    let asked = state.crsFileAsks.getOrDefault(m.crsKey)
    if asked.ask != m.crsAsk: return
    state.crsFileAsks.del(m.crsKey)
    if m.crsProblem.len > 0:
      state.log.add(sevWarning, "project", "The coordinate system \"" & m.crsDef.code.shownCode &
        "\" was not chosen for " & m.crsKey.extractFilename & ": " & m.crsProblem & ".")
    elif state.surveyLoaded(m.crsKey):
      # the file was loaded while the look-up ran: the same refusal as a change asked now
      state.log.add(sevWarning, "project",
        state.fileCrsLockedWords(m.crsKey.extractFilename, asked.origin))
    else:
      let dropped = state.crsChoices.choose(m.crsKey, m.crsDef)
      state.crsChoiceStores[m.crsKey] = asked.store
      if asked.store: state.keepChosenOnCopy(m.crsKey, m.crsDef)
      if dropped.len > 0:
        state.crsChoiceStores.del(dropped)
        state.log.add(sevInfo, "project", "The coordinate system chosen for " &
          dropped.extractFilename & " is forgotten: at most " & $MaxCrsChoices &
          " survey files keep one.")
  of cfProject:
    if m.crsAsk != state.crsProjectAsk: return
    if m.crsProblem.len > 0:
      state.refuseCrs(m.crsDef.code, m.crsProblem)
      return
    if state.crsLocked:
      # the survey came in while the look-up ran
      state.log.add(sevWarning, "project", CrsLockedWords)
      return
    let was = state.mapCrs
    if was.isSome and was.get.code == m.crsDef.code and was.get.wkt == m.crsDef.wkt:
      state.log.add(sevInfo, "project", words & " is " & (if state.inProject: "the project's" else:
        "the run's") & " coordinate system already.")
      return
    if state.inProject:
      p.doc.crs = some(m.crsDef)
      state.projectChanged()
    else: state.runCrs = some(m.crsDef)
    let unit = unitOfWord(m.crsDef.unit)
    state.log.add(sevInfo, "project", (if state.inProject: "The project's coordinate system"
      else: "The coordinate system for this run") & " is now " & words &
      (if unit != suNotGiven: ", in " & $unit else: "") &
      (if state.inProject: "." else: " (no project is open: for this run only)."))
    state.reopenUnderlays()

# ------------------------------------------------------- the map's work --
# What the map shows besides the survey's layers, each made on a job that
# follows what it depends on (`followMapWork`, after every command and
# drained inbox): the relation records the planned spreads need.

func unitSources*(state: AppState): seq[tuple[what: string; unit: SurveyUnit]] =
  ## Each unit the data name for the survey's coordinates, in the order the
  ## map takes them (the first is the map's): the project's coordinate system (or the one
  ## chosen for this run: its axes' unit), then the units confirmed with an
  ## import (or worked out by it from the headers), then each survey file's
  ## (SPS H20, H201), then each open seismic file's: the unit it was
  ## imported with, else its headers' (SEG-Y's measurement system, a CRS:
  ## `headerUnitOf`).
  let crs = state.mapCrs
  if crs.isSome and unitOfWord(crs.get.unit) != suNotGiven:
    result.add ((if state.runCrs == crs: "the coordinate system chosen for this run"
      else: "the project's coordinate system"), unitOfWord(crs.get.unit))
  for j in state.joins:
    if j.units.survey != suNotGiven:
      let i = state.findSession(j.session)
      result.add ((if j.units.surveyFromHeaders: "the survey imported for "
        else: "the units confirmed for ") & (if i >= 0: state.sessions[i].name
        else: "an import"), j.units.survey)
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile and l.layerUnit != suNotGiven:
      result.add (l.name, l.layerUnit)
  for s in state.sessions:
    if s.noSeismic: continue # auxiliary traces have no place on the map
    let j = state.joinedOf(s.id)
    if j >= 0 and state.joins[j].units.file != suNotGiven:
      result.add ((if state.joins[j].units.fileFromHeaders: s.name & "'s headers, as imported"
        else: "the units confirmed for " & s.name & "'s headers"), state.joins[j].units.file)
    else:
      let u = headerUnitOf(s.crs)
      if u != suNotGiven: result.add (s.name & "'s headers", u)

func differingUnits(state: AppState; all: seq[tuple[what: string; unit: SurveyUnit]]):
    seq[SurveyUnit] =
  ## The different units the sources name, the map's first; none when they agree.
  var units: seq[SurveyUnit]
  for (what, u) in all:
    # A seismic file's headers' "feet" may be US survey feet (SEG-Y cannot
    # tell them apart): no disagreement with a survey in US survey feet.
    let loose = u == suFeet and what.endsWith("'s headers") and
      not what.startsWith("the units confirmed")
    if u notin units and not (loose and suUsFeet in all.mapIt(it.unit)): units.add u
  if units.len >= 2: units
  else: @[]

func unitsDisagree*(state: AppState): string =
  ## When the loaded files name different units: what each says and which
  ## the map uses, "map.s says US survey feet, shot.sgy's headers metres:
  ## the map uses US survey feet"; "" when they agree (or none says).
  let all = state.unitSources
  let units = state.differingUnits(all)
  if units.len < 2: return
  var parts: seq[string]
  for u in units:
    var names: seq[string]
    for (what, v) in all:
      if v == u and names.len < 3: names.add what
    parts.add names.join(", ") & " " & $u
  "The coordinates' units disagree (" & parts.join("; ") & "): the map uses " & $units[0] &
    ", the first, and converts nothing"

proc followUnits(state: var AppState) =
  ## Says once in the log when the loaded files' units come to disagree.
  let words = state.unitsDisagree
  if words != state.unitsWarned:
    state.unitsWarned = words
    # Once a session for the same units (stepping through files that say the same
    # does not repeat it with another file's name).
    let kind = state.differingUnits(state.unitSources).mapIt($it).join(",")
    if words.len > 0 and kind notin state.unitsSaid:
      state.unitsSaid.incl kind
      state.log.add(sevWarning, "map", words & ".")

func shownDomain*(state: AppState): RelationDomain =
  ## The domain of the record on show in the main panel: `rdReceiver` for a
  ## receiver gather (told from its stations, `relationside`: a time sliced
  ## receiver gather of one shot is one too), else `rdSource` (a shot, or no record).
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if i >= 0: state.sessions[i].domainOf(g.gather) else: rdSource

func shownPlace*(state: AppState; s: Session; gather: int;
    domain: RelationDomain): Placed =
  ## For a record whose headers name no station of the role its relation
  ## record is found by (a shot's source, a receiver gather's receiver): the
  ## loaded survey files' station at the record's own place (`stationNear`).
  ## Not found when the headers name one, or nothing is there.
  let role = if domain == rdSource: prSource else: prReceiver
  let own = state.survey.findTraces(s.id)
  if own < 0: return
  template l: untyped = state.survey.layers[own]
  var placed = -1
  for t in s.gathers[gather].traces:
    if l.stationOf(role, t).known: return
    if placed < 0: placed = l.pointOf(role, t)
  if placed >= 0:
    let (found, st) = state.survey.stationNear(role, l.points[role].index.x(placed),
      l.points[role].index.y(placed))
    result = (found, st)

func shownSpread*(state: AppState): PlannedSpread =
  ## The spread planned for the record on show in the main panel (its
  ## receivers; for a receiver gather, the receiver's shots): that of the
  ## relation record its check found (`followRecordQc`, as the map's
  ## filters use it), in the loaded relation records or those made from
  ## the template; `record` -1 for none, and while the check runs.
  let domain = state.shownDomain
  result = PlannedSpread(domain: domain)
  let g = state.selection.activeGather
  template q: untyped = state.recordQc
  if q.key.file != g.file or q.key.gather != g.gather or q.key.domain != domain or
      q.record < 0:
    return
  result = state.survey.checkedSpread(state.madeRelations(domain), domain, q.records)
  result.byPlace = q.byPlace

func spreadAt*(state: AppState; p: PointRef): PlannedSpread =
  ## The spread planned at map point `p` when records of the domain shown
  ## are keyed by its role (a source; in a file of receiver gathers, a
  ## receiver): its station's first record. `record` -1 for none.
  let domain = state.shownDomain
  result = PlannedSpread(domain: domain)
  let i = state.survey.find(p.layer)
  if p.role != (if domain == rdSource: prSource else: prReceiver) or i < 0 or
      p.point notin 0 ..< state.survey.layers[i].points[p.role].len:
    return
  template ps: untyped = state.survey.layers[i].points[p.role]
  let st = ps.station[p.point]
  # An open file's own point whose headers name no station: the survey file's at its place.
  let (has, key) = if st.known: (true, stationKeyOf(st))
                   else: state.survey.stationNear(p.role, ps.index.x(p.point), ps.index.y(p.point))
  if has: result = state.survey.plannedSpread(state.madeRelations(domain), domain, key)

func wantedSpreads(state: AppState): SpreadInputs =
  ## The relation records the map's template box and its filter "missing
  ## from the template" need made: none while both are off or the loaded
  ## survey files have them; X records from the template when no X records
  ## are loaded (S and R files are); O records from the X records for a
  ## receiver gather when no O records are loaded (not by the spreads' job: the
  ## survey's one derivation, `derivedReceivers`). With the filter "spread
  ## not the template" on, the X records loaded compared with theirs.
  let planned = state.settings.map.templateBox or mfMissing in state.settings.map.filters
  let compare = mfSpreadDiffers in state.settings.map.filters
  if not (planned or compare): return
  var (sources, receivers, xs, os) = (false, false, false, false)
  var files: seq[tuple[path: string; size: int64; modified: Time]]
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile:
      files.add (l.path, l.size, l.modified)
      sources = sources or l.points[prSource].len > 0
      receivers = receivers or l.points[prReceiver].len > 0
      xs = xs or l.xRuns > 0
      os = os or l.relationRuns > l.xRuns
  if planned and not xs and sources and receivers:
    result = SpreadInputs(files: files, spec: state.settings.map.spreadTemplate,
      needs: {snGenerate})
  elif planned and xs and not os and state.shownDomain == rdReceiver:
    result = SpreadInputs(files: files, needs: {snReceivers})
  if compare and xs:
    result.files = files
    result.needs.incl snCompare

const ReceiversDerived = "The receivers' planned shots are made from the X records (no O " &
  "records are loaded)."

proc followSpreads(state: var AppState) =
  ## Makes the relation records the map needs on a job when what they are
  ## made from changed (the survey files, the template); the records made
  ## before stay until the new ones come, and go when none are needed. A receiver
  ## gather's O records made from the X records are the survey's one derivation
  ## (`derivedFor`), which the Records window reads too: started here, not made again.
  let want = state.wantedSpreads
  template sp: untyped = state.spreads
  if snReceivers in want.needs:
    var ready = true
    discard state.derivedFor(state.surveyXSource, ready)
  if want == sp.inputs: return
  if sp.job != NoJob:
    discard state.jobs.cancel(sp.job)
    sp.replaced.add sp.job
  sp.job = NoJob
  sp.inputs = want
  let made = want.needs - {snReceivers}
  if made == {}:
    let words = if snReceivers in want.needs: @[ReceiversDerived] else: @[]
    if not sp.relations.isNil or sp.words != words or sp.differing.len > 0:
      sp.relations = nil
      sp.words = words
      sp.differing.setLen 0
      sp.compared = 0
      inc sp.revision
  else:
    var paths: seq[string] = @[]
    var places: seq[FilePlace] = @[]
    for f in want.files:
      paths.add f.path
      places.add state.placeOfSurvey(f.path)
    sp.job = state.jobs.submit(JobSpec(title: "Plan the spreads for the map",
      lane: jlBackground, auto: true, reads: paths), spreadWork(paths, places, want.spec, made,
      state.inbox.poster))

proc takeSpreads(state: var AppState; m: sink Msg) =
  ## The relation records the job asked for last made.
  if m.job == state.spreads.job:
    state.spreads.relations = move m.spreads
    state.spreads.words = move m.spreadWords
    if snReceivers in state.spreads.inputs.needs: state.spreads.words.insert(ReceiversDerived, 0)
    state.spreads.differing = move m.differing
    state.spreads.compared = m.compared
    inc state.spreads.revision

func wantsShots(state: AppState): bool =
  ## Whether the listed files' shots are read: while a survey file with
  ## sources is loaded (the map has nothing to match them to otherwise).
  for i in 0 ..< state.survey.layers.len:
    template l: untyped = state.survey.layers[i]
    if l.origin == loSurveyFile and l.points[prSource].len > 0: return true
  false

proc stillHangs(state: AppState; path: string): bool =
  ## Whether a shots job given up on file `path` (it did not answer) still
  ## runs: the file is not tried again meanwhile, as each try that hangs
  ## holds a thread until the drive answers.
  for s in state.shots.stuck:
    if s.path == path and state.jobs.workingOn(s.job): return true

proc queueShots(state: var AppState) =
  ## The listed files whose shots are to be read: seismic, steady, not read
  ## as they are now and not waiting already (later, for one a try given up
  ## on still hangs); and those no longer listed forgotten. Once per change
  ## of the list's entries.
  template x: untyped = state.shots
  if x.listedRev == state.files.entriesRev: return
  x.listedRev = state.files.entriesRev
  var listed: HashSet[string]
  for i in 0 ..< state.files.entries.len:
    template e: untyped = state.files.entries[i]
    # (a signature file is decoded in memory: it has no shots)
    if e.kind.isSeismic and e.kind notin SignatureFileKinds:
      listed.incl e.path
      if e.status == fsSteady and e.path notin x.queued:
        let now = e.path in x.files and x.files[e.path].size == e.size and
          x.files[e.path].modified == e.modified
        if not now:
          if state.stillHangs(e.path): x.later.add (e.path, fs.now() + RetryAfter)
          else: x.pending.add e.path
          x.queued.incl e.path
  var gone: seq[string]
  for path in x.files.keys:
    if path notin listed: gone.add path
  x.forget(state.survey, gone)
  if x.started == MonoTime() and x.pending.len > 0: x.started = fs.now()

proc followShots(state: var AppState) =
  ## Reads the listed files' shots on background jobs, a batch at a time,
  ## while the map can use them (`wantsShots`); a new listing starts again;
  ## a job that does not answer is given up, the file it was on tried again
  ## later and the rest read by the next job.
  template x: untyped = state.shots
  if x.gen != state.files.gen: # another listing
    if x.job != NoJob:
      discard state.jobs.cancel(x.job)
      x.replaced.add x.job
      x.givenUp.add x.job
    x = ShotIndex(gen: state.files.gen, replaced: move x.replaced, stuck: move x.stuck,
      givenUp: move x.givenUp, revision: x.revision + 1, listedRev: -1,
      surveyRev: state.survey.revision)
  if x.surveyRev != state.survey.revision: x.match(state.survey)
  if not state.wantsShots: return
  state.queueShots()
  let now = fs.now()
  var i = 0
  while i < x.later.len:
    if now >= x.later[i].at:
      let path = x.later[i].path
      if not state.stillHangs(path): # (else once that try is back)
        x.stuck.keepItIf(it.path != path)
        x.pending.add path
        x.later.delete(i)
        continue
    inc i
  if x.job != NoJob:
    let info = state.jobs.info(x.job)
    if info.isSome and info.get.state == jsRunning and
        info.get.notAnsweringFor(now) >= StallAfter:
      # The file it is on does not answer: tried again later, the rest now.
      discard state.jobs.cancel(x.job)
      x.replaced.add x.job
      x.givenUp.add x.job
      if x.jobPaths.len > 0:
        x.stuck.add (x.jobPaths[0], x.job)
        x.later.add (x.jobPaths[0], now + RetryAfter)
        x.pending.insert(x.jobPaths[1 .. ^1], 0)
      x.job = NoJob
      x.jobPaths.setLen 0
  # A job given up holds a thread while its drive does not answer: no more
  # than `MaxHanging` of them; the next starts when one comes back.
  if x.givenUp.len > 0: x.givenUp.keepItIf(state.jobs.workingOn(it))
  let waiting = x.job == NoJob and x.pending.len > 0 and x.givenUp.len >= MaxHanging
  if waiting != x.waiting:
    x.waiting = waiting
    inc x.revision
  if x.job == NoJob and x.pending.len > 0 and not waiting:
    let n = min(ShotBatch, x.pending.len)
    x.jobPaths = x.pending[0 ..< n]
    x.pending.delete(0 ..< n)
    var choices: seq[OpenChoice]
    for p in x.jobPaths: choices.add state.openChoices.getOrDefault(p)
    x.job = state.jobs.submit(JobSpec(title: "Find the shots in the folder's files",
      lane: jlBackground, auto: true, reads: x.jobPaths), shotsWork(x.gen, x.jobPaths,
      state.indexCache,
      state.inbox.poster, choices))

proc takeShots(state: var AppState; m: sink Msg) =
  ## A listed file's shots, read by a job of this listing.
  template x: untyped = state.shots
  if m.shotsGen == x.gen:
    let path = m.shots.path
    x.queued.excl path
    x.take(state.survey, move m.shots)
    if x.pending.len == 0 and x.jobPaths.len == 0 and x.later.len == 0:
      x.finished = fs.now()
      let n = x.unplacedShots
      if n > 0 and n != x.unplacedSaid:
        state.log.add(sevInfo, "map", $n & (if n == 1: " shot has" else: " shots have") &
          " no source line and point and " & (if n == 1: "is" else: "are") &
          " not on the map.")
      x.unplacedSaid = n

func qcRelations*(state: AppState; domain: RelationDomain): (ref SurveyGeometry, string) =
  ## The relation records the record shown is checked against: the first
  ## loaded survey file's of `domain`; else for a receiver gather the O records derived from
  ## the X file (`derivedReceivers`, as the Records window reads them); else those made
  ## from the template.
  let i = state.survey.listedLayer(domain)
  let derived = if domain == rdReceiver: state.derivedReceivers else: nil
  if i >= 0: (state.survey.layers[i].relations, state.survey.layers[i].name)
  elif not derived.isNil: (derived, "the O records derived from the X records")
  elif not state.spreads.relations.isNil and state.spreads.relations[].relationCount(domain) > 0:
    (state.spreads.relations, "the template generated")
  else: (nil, "")

func viewOfPanel(state: AppState; k: int): tuple[bi: int; view: BreakView] =
  ## What `shownBreaks` shows for record panel `panels[k]`, without its lists: the result
  ## `bi`, the model, and whether the picks are the model's own.
  let exact = state.guidedIndex(k).exact
  let bi = state.breaksIndex(k)
  result.bi = bi
  if bi < 0: return
  let b = state.breaks[bi]
  result.view = BreakView(key: b.key, revision: b.revision,
    model: state.panels[k].layers[0].display.breakModel, guided: gdOwn)
  if bi != exact:
    result.view.guided = if exact >= 0 and state.breaks[exact].state == bkFailed: gdFailed
                         else: gdMaking
    if result.view.guided == gdFailed: result.view.why = state.breaks[exact].why

func sameView(a, b: BreakView): bool =
  a.key == b.key and a.revision == b.revision and a.model == b.model and a.guided == b.guided and
    a.why == b.why

func madeView(state: AppState; bi: int; v: BreakView): FirstBreaks =
  ## The result `bi` as view `v` says: with its model applied (`withModel`) and the note on
  ## whose picks they are.
  result = state.breaks[bi].withModel(v.model)
  result.guided = v.guided
  if v.guided != gdOwn:
    result.guidedBy = state.breaks[bi].key.guide
    result.guideWhy = v.why

func shownBreaksKept*(state: AppState; k: int): bool =
  ## Whether what `shownBreaks` gives record panel `panels[k]` is kept made (`breakViews`), so
  ## that drawing it on every frame does not apply the rule again.
  let (bi, v) = state.viewOfPanel(k)
  if bi < 0: return false
  for c in state.breakViews:
    if c.sameView(v): return true

type
  TemplateView* = object
    ## What the "Only traces in the template" button of a plot says.
    available*: bool    ## a relation file (or a generated template) is there to check against
    on*: bool           ## the plot's filter asks for it
    known*: bool
      ## the record's template was found, and which of its traces it lists (`shown`, `total`)
    waiting*: bool      ## on, and the record's check has not ended
    shown*, total*: int ## seismic traces the template lists, and seismic traces in the record

func templateAvailable(state: AppState; k: int): bool =
  ## Whether a relation file (or a generated template) is there to check the record
  ## `panels[k]` shows against.
  let i = state.shownFile(k)
  if i < 0: return false
  let domain = state.sessions[i].domainOf(state.panels[k].layers[0].source.gather)
  not state.sessions[i].noSeismic and not state.sessions[i].isSignature and
    not state.qcRelations(domain)[0].isNil

func templateView*(state: AppState; k: int): TemplateView =
  ## The template of the record plot `panels[k]` shows: whether there is a relation file for
  ## it, whether the plot asks for the template's traces only, and, once the record is
  ## checked, how many of its seismic traces the template lists.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return
  if state.shownFile(k) < 0: return
  result.available = state.templateAvailable(k)
  result.on = state.panels[k].layers[0].filter.templateOnly
  let (known, unlisted, total) = state.templateTraces(k)
  result.known = known
  result.total = total
  result.shown = total - unlisted.len
  result.waiting = result.on and not known and
    (state.recordQc.job != NoJob or state.panels[k].templateWait)

func shownBreaks*(state: AppState; k: int): FirstBreaks =
  ## The first-break result of record panel `panels[k]` as its overlay shows it: with the
  ## model it was given, when the panel's display gives one (`withModel`); an empty
  ## result (`bkComputing`) when it has none. While the picks guided by the panel's model are
  ## being made, or when they could not be, another guide's picks are shown and `guided` says
  ## so. Made once for each result and model (`breakViews`), not on every frame.
  let (bi, v) = state.viewOfPanel(k)
  if bi < 0: return FirstBreaks()
  for c in state.breakViews:
    if c.sameView(v): return c.shown
  state.madeView(bi, v)

func lengthUnitKnown(u: SurveyUnit): bool {.inline.} = u in {suMetres, suFeet, suUsFeet}

func fileOffsetUnit(state: AppState; k: int): SurveyUnit =
  ## The unit the file names for the offsets of the record panel `panels[k]`: the import's
  ## when the file is joined, else its header's measurement system; not given when it names
  ## none.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return suNotGiven
  let src = state.panels[k].layers[0].source
  if src.kind != lsRecord: return suNotGiven
  let i = state.findSession(src.file)
  if i < 0: return suNotGiven
  let joined = state.joinedOf(src.file)
  if joined >= 0 and state.joins[joined].units.file != suNotGiven: state.joins[joined].units.file
  else: offsetUnitOf(state.sessions[i].crs)

func surveyLengthUnit(state: AppState): SurveyUnit =
  ## The unit of the project's survey, when it is a length: the one an import confirmed or
  ## read from its headers, else the first survey file's; not given otherwise.
  result = suNotGiven
  for j in state.joins:
    if result == suNotGiven and j.units.survey.lengthUnitKnown: result = j.units.survey
  for l in state.survey.layers:
    if result == suNotGiven and l.origin == loSurveyFile and l.layerUnit.lengthUnitKnown:
      result = l.layerUnit

func breakOffsetUnit*(state: AppState; k: int; shown: FirstBreaks): SurveyUnit =
  ## The unit of the offsets the first-break model of the record panel `panels[k]` shows
  ## was fitted on, as a label (nothing is converted): the survey's when the offsets are the
  ## distance between its positions, else the file's (the import's when the
  ## file is joined, else its header's measurement system, as an analysis reads them); when
  ## the file names none, the project's survey's, if it names a length.
  result = state.fileOffsetUnit(k)
  if result == suNotGiven: result = state.surveyLengthUnit
  # offsets taken from the survey's positions are in the survey's unit
  if shown.fromPositions > 0:
    let src = state.panels[k].layers[0].source
    let joined = if src.kind == lsRecord: state.joinedOf(src.file) else: -1
    if joined >= 0 and state.joins[joined].units.survey.lengthUnitKnown:
      result = state.joins[joined].units.survey

func breakOffsetUnit*(state: AppState; k: int): SurveyUnit =
  ## `breakOffsetUnit` of the result the panel shows now.
  state.breakOffsetUnit(k, state.shownBreaks(k))

func breakUnitFromSurvey*(state: AppState; k: int): bool =
  ## Whether `breakOffsetUnit` is the project's survey's because the file names none.
  state.fileOffsetUnit(k) == suNotGiven and state.surveyLengthUnit != suNotGiven

func recordPanel(state: AppState; file: SessionId; gather: int): int =
  ## The record panel that shows record `gather` of open file `file` (the main panel first);
  ## -1 for none.
  result = -1
  for k in 0 ..< state.panels.len:
    template p: untyped = state.panels[k]
    if p.shows == psTraces and p.layers.len > 0 and p.layers[0].source.kind == lsRecord and
        p.layers[0].source.file == file and p.layers[0].source.gather == gather and
        (result < 0 or p.id == MainPanel):
      result = k

func gatherKilled(state: AppState; i, gather: int): seq[int] =
  ## `killedInTraces` of record `gather` of `sessions[i]`, from the effective edits of a
  ## record panel showing it when they are on hand (`shownKilled`).
  state.shownKilled(state.recordPanel(state.sessions[i].id, gather), i,
    state.sessions[i].gathers[gather].traces)

proc breakKeyOf(state: AppState; k: int; always = false): (bool, BreakKey, int) =
  ## What the first-break overlay of `panels[k]` is of, when it is on (or, with `always`,
  ## would be if it were) and the panel shows a record: its key, and the session's index. The
  ## scope "each trace, around the first break" needs the same result, overlay or not.
  result[2] = -1
  template p: untyped = state.panels[k]
  if p.shows != psTraces or p.layers.len == 0 or not (always or
      p.layers[0].display.firstBreaks or
      p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0]))): return
  let src = p.layers[0].source
  if src.kind != lsRecord: return
  let i = state.findSession(src.file)
  if i < 0 or src.gather notin 0 ..< state.sessions[i].gathers.len: return
  let s = state.sessions[i]
  var off: seq[uint8]
  for c in 0 .. 255:
    if uint8(c) in p.layers[0].filter.components: off.add uint8(c)
  let model = p.layers[0].display.breakModel.bounded
  result = (true, (src.file, src.gather, s.keysRevision,
    state.shownKilled(k, i, s.gathers[src.gather].traces), off,
    (if model.given: model else: BreakModel()), p.layers[0].display.breakPickOn), i)

proc breakKeyFor(state: AppState; i, gather: int): BreakKey =
  ## The key of the first breaks of record `gather` of session `i`: that of a
  ## panel showing it with the overlay on, or with a first-break filter of the map on (so the
  ## noisy-trace test, the overlay and the filters share one result), else its file's keys
  ## with the traces killed in it and no component switched off.
  let filters = state.settings.map.filters * BreakFilters != {}
  for k in 0 ..< state.panels.len:
    let (on, key, j) = state.breakKeyOf(k, always = filters)
    if on and j == i and key.gather == gather:
      # the record's check is not of the given model: it must not start again when that changes
      result = key
      result.guide = BreakModel()
      return
  let s = state.sessions[i]
  (s.id, gather, s.keysRevision, state.gatherKilled(i, gather), newSeq[uint8](), BreakModel(),
    pbSmoothed)

const SignatureNoFilters = NoiseFilters + BreakFilters + {mfMissing, mfUnlisted}
  ## the filters a signature file has no receivers for: the noise test, the first breaks and
  ## the template's

func breakFiltersKey(state: AppState): tuple[on: bool; key: BreakKey; session, panel: int] =
  ## What the map's first-break filters are of, while one is on and a record of a file that is
  ## not a signature is shown: the key the overlay of the panel showing it has, or would have
  ## with the overlay on (else the record's own: no component off, the default picking), the
  ## session's index and that panel's (-1 for none).
  result = (false, default(BreakKey), -1, -1)
  if state.settings.map.filters * BreakFilters == {}: return
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if i < 0 or g.gather notin 0 ..< state.sessions[i].gathers.len or
      state.sessions[i].isSignature: return
  let k = state.recordPanel(g.file, g.gather)
  if k >= 0:
    let (on, key, j) = state.breakKeyOf(k, always = true)
    if on and j == i: return (true, key, i, k)
  let s = state.sessions[i]
  result = (true, (s.id, g.gather, s.keysRevision, state.shownKilled(k, i,
    s.gathers[g.gather].traces), newSeq[uint8](), BreakModel(), pbSmoothed), i, -1)

proc followRecordQc(state: var AppState) =
  ## Reads the record shown on a job for the map's filters when one of
  ## `TraceFilters` is on, or the template box (which draws the relation
  ## record the check finds), and the record (its file, its keys, the
  ## relation records it is checked against, how its traces are matched to
  ## them, the station at its place) changed; what it found before goes.
  ## The samples are read only for a filter that needs them.
  template q: untyped = state.recordQc
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  let shown = i >= 0 and g.gather in 0 ..< state.sessions[i].gathers.len
  var filters = state.settings.map.filters * TraceFilters
  var box = state.settings.map.templateBox or state.wantsTemplate
  if shown and state.sessions[i].isSignature:
    # no receivers: no noise test and no template check (`filterHits` says so)
    filters = filters - SignatureNoFilters
    box = false
  if (filters == {} and not box) or not shown:
    if q.job != NoJob:
      discard state.jobs.cancel(q.job)
      q.replaced.add q.job
    if q.job != NoJob or q.key.file != NoSession:
      q = RecordQc(replaced: move q.replaced, revision: q.revision + 1)
    return
  let s = state.sessions[i]
  let domain = state.shownDomain
  let (rel, against) = state.qcRelations(domain)
  let placed = state.shownPlace(s, g.gather, domain)
  let stations = state.stationsOf(i)
  let samples = filters * SampleFilters != {}
  let tr = s.gathers[g.gather].traces
  var gatherTraces = newSeq[int](tr.len)
  for i in 0 ..< tr.len: gatherTraces[i] = tr.a + i
  let own = state.ownOfTraces(i, gatherTraces)
  let reversed = state.reversedOf(i, gatherTraces)
  let shifts = shiftsOfTraces(state.editsAt(s.path), gatherTraces)
  var work = NoiseWork(on: samples and filters * NoiseFilters != {},
    gather: state.sessions[i].gathered, unitOff: state.sessions[i].gatherUnitOff)
  var share = 0
  if work.on:
    work.settings = state.noiseInEffect.bounded
    work.key = state.breakKeyFor(i, g.gather)
    # (the record's check uses the picks guided by the record's fit, `FirstBreaks.picks`: any
    # guide's result has them; a done one first)
    for b in state.breaks:
      if b.key.sameRecord(work.key) and share != 2:
        if b.state == bkDone: (work.shared, share) = (b, 2)
        elif b.state == bkComputing: share = 1
    if share == 0:
      for b in state.breaks:
        if b.key.sameRecord(work.key):
          share = 2 # failed or stopped: a result too, the job does not ask again
  let units = state.unitSources
  let ask = state.geometryAskOf(i, filters, stations,
    if units.len > 0: units[0].unit else: suNotGiven)
  let key = (s.id, g.gather, s.keysRevision, (if rel.isNil: nil else: cast[pointer](rel)),
    domain, state.settings.join.traceMatch, placed, samples,
    ownKeyOf(state.editsAt(s.path), gatherTraces, state.rulesRevision), work.settings, work.key,
        share, ask,
    state.vendor.gen, state.amplitudeInEffect)
  if key == q.key: return
  if q.job != NoJob:
    discard state.jobs.cancel(q.job)
    q.replaced.add q.job
  q.key = key
  for m in TraceFilters: q.hits[m] = FilterHits(state: fsComputing)
  (q.record, q.byPlace, q.onStations) = (-1'i64, false, false)
  q.records = @[]
  q.noise = NoiseSummary()
  q.geometry = GeometrySummary()
  q.picks = work.on and share == 0
  q.pickKey = work.key
  q.job = NoJob
  inc q.revision
  if share == 1: return # the overlay's job is finding the first breaks: this one follows it
  let at = state.ownHeadersAt(s.id, tr)
  let cached = if at >= 0: state.ownHeaders[at].own else: OwnHeaders()
  q.job = state.jobs.submit(JobSpec(title: "Check the record shown for the map's filters",
    lane: jlBackground, auto: true, reads: @[s.path]), recordQcWork(s.filePtr, s.path, s.id, s.base,
    g.gather, s.gathers[g.gather].traces, domain, (if rel.isNil: nil else: addr rel[]), against,
    state.settings.join.traceMatch, placed, samples,
    own, reversed, shifts, work, state.inbox.poster, s.correlatedView, ask,
    OwnOpen(choice: s.facts.opened.choice, cache: indexCacheFile(state.indexCache, s.path),
      limit: state.ownReadLimit, vendors: state.vendor.gen), cached,
    amplitude = state.amplitudeInEffect))
  if not rel.isNil: state.qcHeld.add (q.job, rel)
  if not stations.isNil: state.qcHeld.add (q.job, stations)

proc nextBreakRevision(state: var AppState): int =
  ## A revision no result had before: a view made of a result is of that result as it was.
  inc state.breakRevisions
  state.breakRevisions

proc keepBreaks(state: var AppState; found: sink FirstBreaks) =
  ## The first breaks a record's check found for itself (`core/recordqc`): kept
  ## for the overlay, which then does not look for them. A result of the same key
  ## that is not done (a job started at the same time) is given up for it.
  for b in state.breaks.mitems:
    if b.key == found.key:
      if b.state == bkDone: return
      if b.job != NoJob:
        discard state.jobs.cancel(b.job)
        state.breaksReplaced.add b.job
      let rev = state.nextBreakRevision
      b = move found
      (b.job, b.revision) = (NoJob, rev)
      return
  found.revision = state.nextBreakRevision
  state.breaks.add found

proc takeRecordQc(state: var AppState; m: sink Msg) =
  ## What the filters' job found in the record it read, while that record,
  ## as it is now, is the one shown.
  template q: untyped = state.recordQc
  if m.qcGeometryOnly and m.qcOwn.rows.len > 0:
    state.keepOwnHeaders(m.qcSession, m.qcTraces, move m.qcOwn)
  if m.job == q.job and m.qcSession == q.key.file and m.qcGather == q.key.gather and
      m.qcKeys == q.key.keys and m.qcGeometryOnly:
    for f in GeometryFilters: q.hits[f] = move m.qcHits[f]
    q.geometry = move m.qcGeometry
    inc q.revision
  elif m.job == q.job and m.qcSession == q.key.file and m.qcGather == q.key.gather and
      m.qcKeys == q.key.keys:
    for f in TraceFilters - GeometryFilters: q.hits[f] = move m.qcHits[f]
    (q.record, q.byPlace, q.onStations) = (m.qcRecord, m.qcByPlace, m.qcOnStations)
    q.records = move m.qcRecords
    q.noise = move m.qcNoise
    q.picks = false
    inc q.revision
    if m.qcPicked:
      state.keepBreaks(move m.qcBreaks)
      q.key.share = 2 # the result it posted is the shared one now: no second job for it

func filterHits*(state: AppState): array[MapFilter, FilterHits] =
  ## What each filter the settings show marks now (the others `fsOff`): in
  ## the record shown, its job's findings (`TraceFilters`), its traces
  ## killed or reversed, its seismic traces the map cannot place (no point
  ## of the role its traces differ in: their receiver, in a receiver gather
  ## their source); and the shots whose listed spread is not the template's.
  let on = state.settings.map.filters
  for f in TraceFilters * on: result[f] = state.recordQc.hits[f]
  if mfBreakOffModel in on: result[mfBreakOffModel] = state.breakFilters.hits.offModel
  if mfBreakOffNeighbours in on:
    result[mfBreakOffNeighbours] = state.breakFilters.hits.offNeighbours
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if state.shownDomain == rdReceiver and state.qcRelations(rdReceiver)[0].isNil and
      not state.surveyXSource.isNil:
    # The O records are being derived from the X records (or that ended without them).
    let why = state.derivedFailed
    for f in [mfMissing, mfUnlisted, mfDuplicate]:
      if f in on:
        result[f] = if why.len > 0: FilterHits(state: fsNotChecked,
                      note: "not checked: the O records were not derived (" & why & ")")
                    else: FilterHits(state: fsComputing,
                      note: "the receivers' shots are being derived from the X records")
  if i >= 0 and state.sessions[i].isSignature:
    for f in SignatureNoFilters * on:
      result[f] = FilterHits(state: fsDone, note: "does not apply to a signature file")
  if i >= 0 and g.gather in 0 ..< state.sessions[i].gathers.len:
    let s = state.sessions[i]
    let traces = s.gathers[g.gather].traces
    for (f, edit) in [(mfKilled, teKilled), (mfReversed, teReversed)]:
      if f in on:
        result[f] = FilterHits(state: fsDone, note: "traces")
        var have: seq[int] = @[]
        if state.keyOf(s.path) in state.edits:
          have = state.edits[state.keyOf(s.path)].listIn(edit, traces)
        if state.traceRules.len > 0 and s.filePtr != nil: # (the rules' too)
          have = sortedUnion(have, state.traceRules.ruleTraces(s.filePtr[], traces,
            if edit == teKilled: rkKilled else: rkReversed))
        for t in have: result[f].traces.add s.base + t
        result[f].count = result[f].traces.len
    if mfNoPosition in on:
      let role = if state.shownDomain == rdReceiver: prSource else: prReceiver
      result[mfNoPosition] = FilterHits(state: fsDone, note: "seismic traces whose " & $role &
        " the map cannot place")
      if state.survey.findTraces(s.id) < 0:
        (result[mfNoPosition].state, result[mfNoPosition].note) = (fsComputing, "")
      else:
        for t in traces:
          if s.file.index.isSeismic(t):
            var placed = false
            for p in state.survey.tracePointsOf(s.base + t):
              if p.role == role: placed = true
            if not placed: result[mfNoPosition].traces.add s.base + t
        result[mfNoPosition].count = result[mfNoPosition].traces.len
  else:
    for f in [mfKilled, mfReversed, mfNoPosition]:
      if f in on: result[f] = FilterHits(state: fsNotChecked, note: "no record is shown")
  if mfSpreadDiffers in on:
    template sp: untyped = state.spreads
    result[mfSpreadDiffers] = if snCompare notin sp.inputs.needs:
        FilterHits(state: fsNotChecked, note: "no relation (X) file is loaded")
      elif sp.job != NoJob: FilterHits(state: fsComputing)
      else: FilterHits(state: fsDone, count: sp.differing.len, note: "shots of the " &
        $sp.compared & " X records")
    if sp.job == NoJob:
      for d in sp.differing: result[mfSpreadDiffers].sources.add d.source

func aroundBuilt*(state: AppState; id: PanelId): int =
  ## How many times the windows of panel `id` were made (`refreshAround`); 0 when it has none.
  ## A pan or a zoom makes none.
  for c in state.arounds:
    if c.panel == id: result = c.built

proc refreshAround(state: var AppState; k: int): bool =
  ## Keeps the windows of record panel `panels[k]` for the scope "each trace, around the first
  ## break" (`core/breaknorm`) up to date with the model its overlay would show
  ## (`shownBreaks`): the centre of each trace is the model's time where the overlay draws
  ## its bar (header alignment added), else interpolated from near neighbours in the order
  ## shown. Made again only when the result, the model, the record or the order changed;
  ## true then, so the caller asks the reader again. `Panel.around` says what it found.
  template p: untyped = state.panels[k]
  var at = -1
  for j, c in state.arounds:
    if c.panel == p.id: at = j
  let wanted = p.layers.len > 0 and
    p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0]))
  if not wanted:
    if at >= 0: state.arounds.delete at
    p.around = AroundInfo()
    return false
  if p.shown.len == 0 or p.layout.traces == 0:
    return false # the reader has not said what is shown (a sort in flight): what was kept stays
  let d = p.layers[0].display
  let (bi, v) = state.viewOfPanel(k)
  var sig = hash(int(p.sourceGen)) !& hash(int(p.orderGen)) !& hash(int(p.samplesGen)) !&
    hash(p.shown.len) !& hash(bi) !& hash(v.revision) !& hash(d.normBeforeMs) !&
    hash(d.normAfterMs) !& hash(p.layout.samples) !& hash(p.layout.dtMs) !& hash(p.layout.t0Ms)
  let stride = max(1, p.shown.len div 64) # (the order shown, sampled: a sort changes it)
  for i in countup(0, p.shown.high, stride): sig = sig !& hash(p.shown[i])
  if bi >= 0:
    sig = sig !& hash(int(state.breaks[bi].state)) !& hash(int(v.guided)) !&
      hash(int(v.model.source)) !& hash(v.model.v1) !& hash(v.model.interceptMs) !&
      hash(v.model.v2) !& hash(v.model.crossover)
  sig = !$sig
  if at >= 0 and state.arounds[at].sig == sig: return false
  var cache = AroundCache(panel: p.id, sig: sig, built: if at >= 0: state.arounds[at].built + 1
                          else: 1)
  var own = newSeq[float64](p.shown.len)
  var modelled = 0
  var breaks = FirstBreaks()
  if bi >= 0: breaks = state.shownBreaks(k)
  for i, t in p.shown:
    let m = breaks.modelOf(t)
    own[i] = if m.isNaN or m.classify == fcInf or m.classify == fcNegInf: NaN
             else: m + breaks.shiftOf(t)
    if not own[i].isNaN: inc modelled
  let centres = centresAround(own).centres
  cache.entries = entriesAround(p.shown, centres)
  # a window the reader would not make (fewer than 8 samples on the record: the model past its
  # end, a window of a sample or two) is a whole-trace trace here, so the count is true
  let layout = p.layout
  func usable(e: WindowEntry): bool =
    let w = windowSpan(e.centreMs, d.normBeforeMs, d.normAfterMs, layout.t0Ms, layout.dtMs, 0,
      layout.samples)
    w.a <= w.b
  cache.entries.keepItIf(it.usable)
  var interpolated = 0
  for i, t in p.shown:
    if own[i].isNaN and not cache.entries.centreOf(t).isNaN: inc interpolated
  let i = state.shownFile(k)
  let waiting = modelled == 0 and ((bi >= 0 and breaks.state == bkComputing) or
    (bi < 0 and i >= 0 and not state.sessions[i].derived and
    p.layers[0].source.kind == lsRecord))
  cache.info = AroundInfo(traces: p.shown.len, interpolated: interpolated,
    mode: if modelled > 0: amOn elif waiting: amWaiting else: amNoModel)
  cache.info.whole = if cache.info.mode == amOn: p.shown.len - cache.entries.len
                     else: p.shown.len
  p.around = cache.info
  if at >= 0: state.arounds[at] = cache else: state.arounds.add cache
  true

proc followFirstBreaks(state: var AppState) =
  ## The first-break overlay's jobs follow what the panels show: a record a
  ## panel with the overlay on shows, as its file's keys and killed traces
  ## are now, is found once (`core/firstbreakjobs`) and kept (the last few
  ## records stay, so stepping back is instant); a result or a job of a key
  ## no panel wants any more (an edit, a join, another record of the same
  ## panel) is dropped, and a job still running is cancelled.
  var wanted: seq[(BreakKey, int)]
  for k in 0 ..< state.panels.len:
    let (on, key, i) = state.breakKeyOf(k)
    if on and (key, i) notin wanted: wanted.add (key, i)
  # the map's first-break filters ask for the same result, with the overlay off too
  let forFilters = state.breakFiltersKey
  if forFilters.on and not state.sessions[forFilters.session].gathered and
      (forFilters.key, forFilters.session) notin wanted:
    wanted.add (forFilters.key, forFilters.session)
  # one result per record and guide: two panels on one record with different models each keep
  # theirs, and neither is given up for the other's
  var kept: seq[FirstBreaks]
  for b in state.breaks.mitems:
    var superseded = state.findSession(b.key.file) < 0
    var wantedNow = false
    for (key, _) in wanted:
      if key == b.key: wantedNow = true
      elif b.key.supersededBy(key):
        superseded = true
    # a result no panel wants is kept only when done (to show while another guide's picks are
    # made, or to step back to); a failed one goes, so asking again picks again
    if superseded or (not wantedNow and b.state != bkDone):
      if b.job != NoJob:
        discard state.jobs.cancel(b.job)
        state.breaksReplaced.add b.job
    else: kept.add move b
  func wantedKey(wanted: seq[(BreakKey, int)]; key: BreakKey): bool =
    for (k, _) in wanted:
      if k == key: return true
  for (key, _) in wanted: # at most a few guides a record: the oldest no panel wants go
    var count = 0
    for b in kept:
      if b.key.sameRecord(key): inc count
    var j = 0
    while count > MaxGuidesPerRecord and j < kept.len:
      if kept[j].key.sameRecord(key) and kept[j].state != bkComputing and
          not wanted.wantedKey(kept[j].key):
        kept.delete j
        dec count
      else: inc j
  var j = 0
  while kept.len > MaxBreakRecords and j < kept.len:
    if kept[j].state != bkComputing and not wanted.wantedKey(kept[j].key): kept.delete j
    else: inc j
  state.breaks = kept
  for (key, i) in wanted:
    var have = false
    let s = state.sessions[i]
    let traces = s.gathers[key.gather].traces
    for b in state.breaks:
      if b.key == key: have = true # computing, done or failed: an answer, never asked again
    # the record's check is finding them itself (`RecordQc.picks`, guided by the record's fit):
    # its answer is kept
    have = have or (not key.guide.given and state.recordQc.job != NoJob and
      state.recordQc.picks and state.recordQc.pickKey == key)
    if not have and s.findsFirstBreaks:
      var b = FirstBreaks(key: key, state: bkComputing, first: traces.a)
      b.job = state.jobs.submit(JobSpec(title: "Find the first breaks of the record shown",
        lane: jlBackground, auto: true, reads: @[s.path]), firstBreaksWork(s.filePtr, s.path,
        key, traces, state.inbox.poster, gather = s.gathered, unitOff = s.gatherUnitOff))
      state.breaks.add b
  # what each panel's overlay shows, made again only when its result or model changed
  var views: seq[BreakView]
  for k in 0 ..< state.panels.len:
    var (bi, v) = state.viewOfPanel(k)
    if bi >= 0:
      var found = false
      for c in state.breakViews.mitems:
        if not found and c.sameView(v):
          views.add move c
          found = true
      if not found:
        v.shown = state.madeView(bi, v)
        views.add v
  state.breakViews = views
  # a panel that scales its traces on windows around the expected first break follows the model
  for k in 0 ..< state.panels.len:
    if state.refreshAround(k) and state.panels[k].laidOut:
      state.resample(k)

proc followBreakFilters(state: var AppState) =
  ## The map's first-break filters follow the result the overlay shows for the record shown
  ## (`shownBreaks` of its panel), or would show with the overlay on: one result, so the flags
  ## on the map and on the plot are the same traces. Made again only when that changes.
  template bf: untyped = state.breakFilters
  let (on, key, i, k) = state.breakFiltersKey
  var made = (on: state.settings.map.filters * BreakFilters, file: NoSession, gather: -1,
    base: 0, key: key, revision: -1, model: BreakModel(), guided: gdOwn, state: bkComputing,
    why: "")
  var shown = FirstBreaks()
  var found = false
  if on:
    let s = state.sessions[i]
    (made.file, made.gather, made.base) = (s.id, key.gather, s.base)
    if s.derived:
      made.why = if s.gathered: GatherFilterWhy
                 else: "no first breaks are found for a record derived from another file"
    elif k >= 0:
      let (bi, v) = state.viewOfPanel(k)
      if bi >= 0:
        (made.key, made.revision, made.model, made.guided) = (v.key, v.revision, v.model,
          v.guided)
        made.state = state.breaks[bi].state
        found = true
    else:
      for b in state.breaks:
        if b.key == key:
          (made.revision, made.state, found) = (b.revision, b.state, true)
  elif made.on != {}:
    made.why = "no record is shown"
  if made == bf.made and bf.revision > 0: return
  bf.made = made
  inc bf.revision
  if made.on == {}: bf.hits = BreakFilterHits()
  elif made.why.len > 0:
    bf.hits = BreakFilterHits(offModel: FilterHits(state: fsNotChecked, note: made.why),
      offNeighbours: FilterHits(state: fsNotChecked, note: made.why))
  elif not found:
    bf.hits = FirstBreaks().filterHitsOf(made.base) # (computing: its job is asked for)
  else:
    if k >= 0: shown = state.shownBreaks(k)
    else:
      for b in state.breaks:
        if b.key == key: shown = b
    bf.hits = shown.filterHitsOf(made.base)

func breakFilterWords*(state: AppState): string {.inline.} =
  ## The traces the first-break filters do not judge, in a line (no break found, beyond the
  ## offsets where breaks are seen); "" when none, or while no first-break filter is on.
  state.breakFilters.hits.notJudged

func breakFilterRevision*(state: AppState): int {.inline.} =
  ## Bumped whenever what the first-break filters show changes.
  state.breakFilters.revision

proc takeFirstBreaks(state: var AppState; m: sink Msg) =
  ## A record's first breaks, while its key is still wanted; the answer of a
  ## job given up for a newer key is dropped.
  for b in state.breaks.mitems:
    if b.job == m.job and b.job != NoJob:
      let (job, key, rev) = (b.job, b.key, state.nextBreakRevision)
      b = move m.breaks
      (b.job, b.key, b.revision) = (job, key, rev)
      return

proc endBreaksWork(state: var AppState; job: JobInfo): bool =
  ## A first-break job ended: forgotten, a failure or a stop said on its
  ## result; false when `job` is none of them.
  let gone = state.breaksReplaced.find(job.id)
  if gone >= 0:
    state.breaksReplaced.delete gone
    return true
  for b in state.breaks.mitems:
    if b.job == job.id:
      b.job = NoJob
      if b.state == bkComputing:
        b.state = bkFailed
        b.why = if job.state == jsFailed: "the record could not be read: " & job.error
                else: "stopped"
        b.revision = state.nextBreakRevision
      return true

proc followMapWork(state: var AppState) =
  ## After every command and drained inbox: the map's jobs follow what they
  ## depend on.
  state.followSpreads()
  state.followShots()
  state.followRecordQc()
  state.followFirstBreaks()
  state.followBreakFilters()
  state.followUnits()

proc endMapWork(state: var AppState; job: JobInfo): bool =
  ## A job of the map's ended: forgotten, a failure said; false when `job`
  ## is none of them.
  if job.abandoned: # its work still runs, and reads them: kept until it is back
    for c in state.qcHeld:
      if c.job == job.id: state.leftChecks.add c
  state.qcHeld.keepItIf(it.job != job.id) # the relations it read
  template q: untyped = state.recordQc
  let gone = q.replaced.find(job.id)
  if gone >= 0:
    q.replaced.delete(gone)
    return true
  if job.id == q.job:
    q.job = NoJob
    if job.state in {jsFailed, jsCancelled}:
      for f in TraceFilters:
        if q.hits[f].state == fsComputing:
          q.hits[f] = FilterHits(state: fsNotChecked, note: (if job.state == jsFailed:
            "the record could not be read: " & job.error else: "the check was cancelled"))
      inc q.revision
    return true
  template x: untyped = state.shots
  let given = x.replaced.find(job.id)
  if given >= 0:
    x.replaced.delete(given)
    return true
  if job.id == x.job:
    # Its files not answered (it failed, or was cancelled in the Jobs
    # window): tried again later.
    if job.abandoned: x.givenUp.add job.id # its work still hangs
    x.job = NoJob
    for path in x.jobPaths: x.later.add (path, fs.now() + RetryAfter)
    x.jobPaths.setLen 0
    if job.state == jsFailed:
      state.log.add(sevWarning, "map", "The shots in the folder's files could not all be " &
        "read: " & job.error & ". They are tried again in a minute.")
    return true
  let replaced = state.spreads.replaced.find(job.id)
  if replaced >= 0:
    state.spreads.replaced.delete(replaced)
    return true
  result = job.id == state.spreads.job
  if result:
    state.spreads.job = NoJob
    if job.state == jsFailed:
      state.spreads.words = @["The planned spreads could not be made: " & job.error & "."]
      inc state.spreads.revision
      state.log.add(sevWarning, "map", state.spreads.words[0])

proc showHeldBack(state: var AppState; path: string) =
  ## Panels that could not show `path` while a job had it to itself (the close
  ## of the open it replaced, still queued when the new one was shown) are
  ## shown now that the job has ended.
  var again: seq[int]
  var kept: seq[PanelId]
  for id in state.heldBack:
    let k = state.findPanel(id)
    if k < 0: continue
    var mine = false
    if state.panels[k].layers.len > 0:
      let src = state.panels[k].layers[0].source
      if src.kind == lsRecord:
        let i = state.findSession(src.file)
        if i >= 0 and state.sessions[i].path == path: mine = true
    if mine: again.add k
    else: kept.add id
  state.heldBack = kept
  for k in again: state.newSource(k)

proc refreshCompare(state: var AppState)

proc pauseLeapReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## leap-second re-read that needs it to itself; their tiles stay drawn.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.leapPaused:
        state.leapPaused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc resumeLeapReaders(state: var AppState) =
  ## The panels the leap-second re-read paused show their file again.
  for id in state.leapPaused:
    let k = state.findPanel(id)
    let i = if k >= 0: state.shownFile(k) else: -1
    if i >= 0:
      template p: untyped = state.panels[k]
      let s = state.sessions[i]
      let g = p.layers[0].source.gather
      if p.laidOut and p.layout.traces > 0 and not state.readers[k].isNil and
          g in 0 ..< s.gathers.len and state.jobs.hold(s.path):
        if p.view.traces.width > 0:
          p.carry = p.view
          p.carryLayout = p.layout
        inc p.requestGen
        p.sourceGen = p.requestGen
        p.samplesGen = p.requestGen
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id,
          path: s.path, size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order))
      else:
        state.newSource(k)
  state.leapPaused.setLen 0

proc followLeap(state: var AppState) =
  ## The next open file has its times read again, once no import, station-move
  ## job or other leap job holds a file.
  if state.leapJob != NoJob or state.movesJob != NoJob or state.importing: return
  while state.leapQueue.len > 0:
    let id = state.leapQueue[0]
    state.leapQueue.delete(0)
    let i = state.findSession(id)
    if i >= 0:
      let s = state.sessions[i]
      if not s.isSignature and not s.gathered:
        state.pauseLeapReaders(s.path)
        state.leapSession = id
        state.leapName = s.name
        state.leapDone = false
        state.leapChanged = false
        state.leapJob = state.jobs.submit(JobSpec(title: "Read times again for " & s.name,
          lane: jlInteractive, exclusive: @[s.path]), leapRereadWork(s.filePtr, s.path, s.id,
          state.jobs.holdRelease, state.inbox.poster))
        return

proc queueLeapReads(state: var AppState) =
  ## Every open file that is not a signature waits to have its times read again.
  for s in state.sessions:
    if not s.isSignature and not s.gathered and s.id notin state.leapQueue:
      state.leapQueue.add s.id

proc adoptLeap(state: var AppState; table: LeapTable; said: string; save = true) =
  ## Makes `table` the one in use, writes it when `save` and a settings folder
  ## is kept, says `said`, and reads open files' times again. A file that was
  ## read and refused is adopted with `save` false: the file is left as it is.
  useLeapTable(table)
  inc state.leapGen
  publishLeapGen(state.leapGen)
  let path = state.leapFilePath()
  if save and path.len == 0:
    state.log.add(sevWarning, "leap seconds",
      "There is no settings folder, so the leap-second table was not saved.")
  elif save:
    state.diskIo.replace(path, leapTableNif(table), "the leap-second table",
      failNote = "The table is used for this run only.")
  if said.len > 0: state.log.add(sevInfo, "leap seconds", said)
  state.queueLeapReads()
  state.followLeap()

proc reloadLeaps(state: var AppState) =
  ## Reads the leap-second file again, off this thread. A missing settings
  ## folder is said and changes nothing.
  let path = state.leapFilePath()
  if path.len == 0:
    state.log.add(sevWarning, "leap seconds",
      "There is no settings folder, so there is no leap-second file to read.")
    return
  state.diskIo.read(path, rpLeapFile, 1 shl 20)

proc finishMoves(state: var AppState; job: JobInfo) =
  ## The station-move job ended: the panels it paused read their file again,
  ## and a file whose keys changed has its positions read again.
  state.resumeMoveReaders()
  let session = state.movesSession
  let changed = state.movesChanged
  let revision = state.movesRevision
  let done = state.movesDone
  state.movesJob = NoJob
  state.movesDone = false
  state.movesChanged = 0
  if job.state == jsDone and done:
    let i = state.findSession(session)
    if i >= 0 and changed > 0:
      let s = state.sessions[i]
      s.setKeysRevision(revision)
      state.readPositions(s)
      state.log.add(sevInfo, s.name, "Station moves applied to " & plural(changed, "trace") &
        " of " & s.name & ".")
  elif job.state == jsFailed:
    state.log.add(sevError, "station moves", "Station moves were not applied: " & job.error & ".")

proc finishLeap(state: var AppState; job: JobInfo) =
  ## The leap-second re-read ended: the panels it paused show their file again,
  ## and a file whose keys changed publishes the new revision. A failure or a
  ## cancel is said. A file gone meanwhile is left.
  state.resumeLeapReaders()
  let session = state.leapSession
  let changed = state.leapChanged
  let revision = state.leapRevision
  let done = state.leapDone
  state.leapJob = NoJob
  state.leapDone = false
  state.leapChanged = false
  if job.state == jsDone and done:
    let i = state.findSession(session)
    if i >= 0 and changed:
      state.sessions[i].setKeysRevision(revision)
  elif job.state == jsFailed:
    state.log.add(sevError, "leap seconds", "Times were not read again: " & job.error & ".")
  elif job.state == jsCancelled:
    state.log.add(sevWarning, "leap seconds", "Times of " & state.leapName &
      " were not read again; they use the earlier leap-second table until it is reopened.")

proc finishCut(state: var AppState; job: JobInfo) =
  ## The slice by shot log ended: its sentences go to the log, and the dialog
  ## has its outcome line and, when a file was written, the file's path.
  let res = if state.cutSink.isNil: CutResult() else: state.cutSink.result
  state.cutJob = NoJob
  state.cutSink = nil
  state.cutPath = ""
  let name = res.path.extractFilename
  if job.state == jsDone and res.ok:
    for line in res.lines: state.log.add(sevInfo, "slice by shot log", line)
    state.cutPath = res.path
    state.cutOutcome = (if res.lines.len > 0: res.lines[0] else: "Sliced.") & " Written to " &
      name & "."
  elif job.state == jsCancelled:
    state.cutOutcome = "The slice was cancelled" &
      (if res.removed: "; the partial file was removed." else: ".")
    state.log.add(sevWarning, "slice by shot log", state.cutOutcome)
  else:
    let why = if res.reason.len > 0: res.reason
              elif job.error.len > 0: job.error
              else: "the slice did not finish"
    state.cutOutcome = "The slice failed: " & why
    state.log.add(sevError, "slice by shot log", state.cutOutcome)

proc finishSps(state: var AppState; job: JobInfo) =
  ## The SPS export ended: the Messages say what was written and what was left
  ## out, and the shot log window has the outcome and the file's path.
  let res = if state.spsSink.isNil: ShotSpsResult() else: state.spsSink.result
  let dest = if state.spsSink.isNil: "" else: state.spsSink.dest
  state.spsJob = NoJob
  state.spsSink = nil
  state.spsPath = ""
  let name = dest.extractFilename
  if job.state == jsDone and res.error.len == 0:
    state.spsPath = dest
    state.spsOutcome = spsSentences(res, name)
    state.log.add(sevInfo, "export SPS", state.spsOutcome)
  elif job.state == jsCancelled:
    state.spsOutcome = "The SPS export was cancelled."
    state.log.add(sevWarning, "export SPS", state.spsOutcome)
  else:
    let why = if res.error.len > 0: res.error
              elif job.error.len > 0: job.error
              else: "the export did not finish"
    state.spsOutcome = "The SPS export failed: " & why
    state.log.add(sevError, "export SPS", state.spsOutcome)

proc finishAutoO(state: var AppState; job: JobInfo) =
  ## The job that makes an import's O file ended: the Messages say what became of it. A file made
  ## is loaded as one more survey file, and the project keeps it once it is (`keepMadeO`); when
  ## it was not made, the survey stays as imported, with its X records only, and the project
  ## keeps no O file. A failure is said once: the same X files are not tried again by
  ## themselves this session (`ensureO`).
  let sink = state.autoSink
  let plan = state.autoPlan
  state.autoJob = NoJob
  state.autoSink = nil
  state.autoPlan = AutoOPlan()
  state.oPath = ""
  const Stays = " The survey stays as imported, with its X records only."
  if sink.isNil: return
  var failed = false
  if job.state == jsCancelled:
    state.oOutcome = "Making the O file was cancelled." & Stays
    state.log.add(sevWarning, "O file", state.oOutcome)
    state.dropMadeLayers()
  elif job.state != jsDone:
    state.oOutcome = "The O file was not made: " & (if job.error.len > 0:
      job.error.splitLines()[0] else: "it did not finish") & "." & Stays
    state.log.add(sevError, "O file", state.oOutcome)
    state.dropMadeLayers()
    failed = true
  else:
    state.oOutcome = autoOSentences(sink, plan.names, plan.previous)
    case sink.kind
    of aoMade, aoReplaced, aoCurrent:
      state.oPath = sink.path
      state.log.add(sevInfo, "O file", state.oOutcome)
      let k = state.oFailed.find(plan.identity)
      if k >= 0: state.oFailed.delete(k)
      var stillThere = true
      for p in plan.sources: stillThere = stillThere and state.survey.findFile(p) >= 0
      if not stillThere or state.project.dir != plan.projectDir:
        state.log.add(sevWarning, "O file", sink.path.extractFilename & " is not loaded: " &
          "the survey or the project it was made for is not there any more.")
      else:
        state.autoAwaits = sink.path
        state.autoFor = plan.sources
        state.loadSurvey(sink.path, quiet = true, lines = plan.options)
        if state.loading.len == 0 or state.loading[^1].path != sink.path:
          state.autoAwaits = "" # refused, or loaded already: nothing to wait for
          state.autoFor.setLen 0
    of aoMemory, aoNone:
      state.oOutcome.add Stays
      state.log.add(sevWarning, "O file", state.oOutcome)
      state.dropMadeLayers()
      failed = true
    of aoFailed:
      state.oOutcome.add Stays
      state.log.add(sevError, "O file", state.oOutcome)
      state.dropMadeLayers()
      failed = true
  if failed and plan.identity notin state.oFailed: state.oFailed.add plan.identity

proc releaseSurvey(state: AppState; job: JobInfo) =
  ## Lets go of the geometries `job` read (`holdGeometry`) and of what else it was given by
  ## address (`holdRef`).
  for c in state.batchSurvey.held:
    if c.job == job.id and job.abandoned: state.batchSurvey.left.add c # its work still runs
  state.batchSurvey.held.keepItIf(it.job != job.id)
  for c in state.batchSurvey.pins:
    if c.job == job.id and job.abandoned: state.batchSurvey.pinsLeft.add c
  state.batchSurvey.pins.keepItIf(it.job != job.id)

proc kindFromOpen(state: var AppState) =
  ## The shown file's facts (`recFacts`, read from its own header keys) give its row of Files
  ## its kind: the whole file read as the probe reads it, so it wins over the probe's answer.
  ## Only for the file as listed (its size and time as the session opened it) and the keys and
  ## vendor maps the facts were made with; a joined or moved file keeps the probe's answer.
  let s = state.findSession(SessionId(state.recKey.session))
  let i = state.files.find(state.recPath)
  if s < 0 or i < 0 or state.recKey.vendors != state.vendor.gen or
      state.sessions[s].keysRevision != state.recKey.revision: return
  template e: untyped = state.files.entries[i]
  let sz = state.sessions[s].size
  if sz < 0 or sz != e.size or state.sessions[s].modified != e.modified: return
  if e.kindState != ksKnown or e.recording != state.recFacts.kind or
      e.traceOrder != state.recFacts.order:
    e.kindState = ksKnown
    e.recording = state.recFacts.kind
    e.traceOrder = state.recFacts.order
    state.files.changedAt(i)
  state.kindCache.remember(KindAnswer(path: e.path, size: e.size, modified: e.modified,
    state: ksKnown, kind: e.recording, order: e.traceOrder), state.vendor.gen, state.files)

proc startKinds(state: var AppState) =
  ## Starts a job on the peeks lane (the file headers read for what they say, a lane of its own
  ## so that it holds no record QC, first breaks or next-file preparation, and a drive that does
  ## not answer holds nothing but this and the survey units) that reads the kind of recording
  ## of the listed seismic
  ## files not read yet (`kindsWork`), unless one runs: it ends, and this runs again, so files
  ## listed or changed meanwhile are read too. A job reads at most `KindBatch` files (and gives
  ## way after `KindTurn`): the next job is submitted when it ends, behind what was queued on the
  ## lane meanwhile (a survey file's units), so that waits for one batch, not for the folder. A
  ## file being written waits until it is steady.
  ## A file whose kind was read before, as it is now and under the vendor maps in force
  ## (`kindCache`), takes that answer and is not read again.
  if state.kindJob != NoJob: return
  var asks: seq[WatchedFile] = @[]
  for i in 0 ..< state.files.entries.len:
    template e: untyped = state.files.entries[i]
    if e.kind.isSeismic and e.kindState == ksUnread and e.status != fsWriting:
      let had = state.kindCache.cachedKind(e, state.vendor.gen)
      if had.isSome:
        e.kindState = had.get.state
        e.recording = had.get.kind
        e.traceOrder = had.get.order
        state.showTreat(e)
        state.files.changedAt(i)
      elif asks.len < KindBatch:
        asks.add WatchedFile(path: e.path, size: e.size, modified: e.modified)
  if asks.len > 0:
    var known: seq[tuple[path: string; id: FileIdentity]] = @[]
    for a in asks:
      let id = state.knownIdentity(a.path)
      if id.fullKnown: known.add (a.path, id)
    state.kindJob = state.jobs.submit(JobSpec(title: "Read what the files are",
      lane: jlPeeks), kindsWork(state.files.gen, state.vendor.gen, asks, currentVendors(),
      state.recordsAccess, known, state.inbox.poster))

proc rereadKinds(state: var AppState) =
  ## The vendor maps in force changed: a start time may now come from a vendor block, so every
  ## kind read is stale. The job reading them stops, every row is unread again, and the kinds
  ## are read anew.
  if state.kindJob != NoJob:
    discard state.jobs.cancel(state.kindJob)
    state.oldScans.add state.kindJob # it ends quietly
    state.kindJob = NoJob
  for i in 0 ..< state.files.entries.len:
    if state.files.entries[i].kindState != ksUnread:
      state.files.entries[i].kindState = ksUnread
      state.files.changedAt(i)
  state.startKinds()

proc needCrsCatalog*(state: var AppState) =
  ## Asks for the list of coordinate systems: the first call starts the job,
  ## later ones (while it reads, or once it is read) do nothing. After a job
  ## that was cancelled or failed, a later call starts it again; not in a build
  ## with no coordinate library, which says so for good.
  if state.catalog.status == catIdle or
      (state.catalog.status == catUnavailable and state.catalog.retry):
    state.catalog = CrsCatalog(status: catLoading)
    state.catalogJob = state.jobs.submit(JobSpec(title: "List the coordinate systems",
      lane: jlInteractive), crsCatalogWork(state.inbox.poster))

proc onFinished(state: var AppState; job: JobInfo) =
  ## Says how a job ended, and lets go of what the state kept for it.
  # Messages were taken already. An underlay open that posted nothing is still opening
  # on this job: refuse it. A clean return after a cancel keeps `cancelRequested`.
  state.underlayJobEnded(job.id, job.state == jsCancelled or job.cancelRequested)
  if job.id == state.cutJob:
    state.finishCut(job)
    return
  if job.id == state.gatherJob:
    state.gatherJob = NoJob
    if job.state == jsFailed:
      state.log.add(sevWarning, "receiver gather", "The receiver gather could not be made: " &
        job.error.splitLines()[0])
    elif job.state == jsCancelled:
      state.log.add(sevInfo, "receiver gather", "The receiver gather was cancelled.")
    return
  if job.id == state.spsJob:
    state.finishSps(job)
    return
  if job.id == state.autoJob:
    state.finishAutoO(job)
    return
  if job.id == state.stJob:
    state.stJob = NoJob
    if job.state == jsDone and state.stSink != nil:
      state.stMap = state.stSink.map
      state.stHave = true
      state.stSink = nil
      state.applyShotTraces()
    else:
      state.stSink = nil
      state.stWant = -1
      if job.state == jsFailed:
        state.log.add(sevWarning, "Shot log", "The traces could not be told to shots: " &
          job.error.splitLines()[0])
    return
  if job.id == state.recJob:
    state.recJob = NoJob
    # whatever the end, this is the answer for `recKey`: the job is not started again
    state.recFacts = RecordingFacts()
    state.recWhy = ""
    var ownKeys = false
    if job.state == jsDone and state.recSink != nil:
      state.recFacts = state.recSink.facts
      ownKeys = state.recSink.ownKeys
      if not state.recFacts.ready: state.recWhy = NoLiveTraceWords
    else:
      state.recWhy = if job.error.len > 0: job.error.splitLines()[0]
                     else: "The recording could not be read."
    state.recHave = true
    state.recSink = nil
    if state.recFacts.ready and ownKeys: state.kindFromOpen()
    return
  if job.id == state.vfJob:
    state.vfJob = NoJob
    # a job that failed gives the answer "none", so the file is not asked again every frame
    if state.vendorFields(state.vfKey.session).isNone and state.vfKey.vendors == state.vendor.gen:
      state.vfLists.add VendorFieldList(session: state.vfKey.session,
        vendors: state.vfKey.vendors)
    return
  if job.id == state.leapJob:
    state.finishLeap(job)
    return
  if job.id == state.movesJob:
    state.finishMoves(job)
    return
  if state.takeShotLog(job): return
  if state.takeCorrelate(job): return
  if job.id == state.comparePicJob and job.state == jsFailed:
    state.comparePicJob = NoJob
    if job.error.len > 0:
      state.log.add(sevWarning, "compare", "The comparison could not be drawn: " &
        job.error & ".")
  if job.state in {jsCancelled, jsFailed}:
    let waiting = state.compareA.waiting or state.compareB.waiting
    let why = if job.error.len > 0: job.error else: "the copy was cancelled"
    if state.compareA.waiting and state.compareJobA == job.id:
      state.compareA.waiting = false
      state.compareA.filled = false
      state.compareA.problem = why
    if state.compareB.waiting and state.compareJobB == job.id:
      state.compareB.waiting = false
      state.compareB.filled = false
      state.compareB.problem = why
    if waiting and not (state.compareA.waiting or state.compareB.waiting):
      state.refreshCompare()
  if state.endProjectWork(job): return
  if state.endMapWork(job): return
  if state.endBreaksWork(job): return
  if state.endMemoryWork(job): return
  if job.id == state.catalogJob:
    state.catalogJob = NoJob
    if state.catalog.status == catLoading:
      # It posted before it finished, unless it was cancelled or failed.
      state.catalog.status = catUnavailable
      state.catalog.retry = true
      state.catalog.reason = if job.state == jsFailed: "the list failed (" & job.error & ")"
        else: "the list was not read (the reading was stopped)"
    return
  for k, h in state.headJobs:
    if h.job == job.id:
      # Its head was posted before it finished, unless it was cancelled or failed.
      let i = state.surveyHead(h.path)
      if i >= 0 and not state.heads[i].done:
        state.heads[i].done = true
        state.heads[i].problem = if job.state == jsFailed: "its headers cannot be read (" &
          job.error & ")" else: "its headers were not read (the reading was stopped)"
      state.headJobs.delete(k)
      return
  # A carried join's end is said by endJoin's drop line alone (not again here).
  let carriedEnd = job.id == state.joining.job and state.joining.carried
  if job.id == state.joining.job:
    case job.state
    of jsDone:
      if state.joining.cleared:
        # Clear survey came meanwhile: never recorded, and keys it changed go
        let session = state.joining.session
        let changed = state.joining.joined
        state.endJoin(joCancelled)
        if changed: state.dropKeys(session)
      elif state.joining.step == jpJoining:
        if state.joining.joined: state.endJoin(joJoined)
        else: state.endJoin(joFailed, "it ended without matching")
      else: state.endJoin(joCancelled) # the file was closed before its plan came
    of jsCancelled: state.endJoin(joCancelled)
    of jsFailed: state.endJoin(joFailed, job.error)
    of jsQueued, jsRunning: discard
  if job.id == state.preparing.job: # quietly: the user did not ask
    if job.state == jsFailed: state.prepareFailed = state.preparing.path
    state.preparing = (NoJob, "")
    return
  if job.abandoned: # its work still runs, and reads them: kept until it is back
    for c in state.checking:
      if c.job == job.id: state.leftChecks.add c
  state.checking.keepItIf(it.job != job.id) # the relations a check read
  for e in state.derived.entries.mitems:
    if e.job == job.id:
      e.job = NoJob
      if e.relations.isNil and job.state in {jsCancelled, jsFailed}:
        # the cells say so; not derived again until the user asks (a file opened, Retry)
        let why = if job.state == jsCancelled: "cancelled" else: job.error
        e.failed = why
        for s in state.sessions:
          var receivers = false
          for r in s.records:
            if r.side == sdReceiver: receivers = true
          if receivers:
            s.setCheckNote("not checked: the O records were not derived (" & why & ")")
  for i in 0 ..< state.loading.len:
    if state.loading[i].job == job.id: # (one that posted its layer was let go of then)
      let x = state.loading[i]
      state.loading.delete(i)
      let name = x.path.extractFilename
      if x.session == NoSession:
        case job.state
        of jsFailed:
          state.log.add(sevError, name, "Cannot load " & x.path & ": " & job.error & ".")
          state.failed(x.path)
        of jsCancelled: state.log.add(sevInfo, name, "Loading " & name & " was cancelled.")
        else: discard
        if x.path == state.autoAwaits: # the made O file has no layer: nothing waits for it
          state.autoAwaits = ""
          state.autoFor.setLen 0
        let dropped = state.droppedLoads.find(job.id)
        if dropped >= 0: state.droppedLoads.delete(dropped)
        state.loaded(job.id, NoSurveyLayer)
      elif job.state == jsFailed:
        state.log.add(sevWarning, name, "Cannot read the positions in " & name & ": " &
          job.error & ".")
      return
  for i, p in state.opening:
    if p.job == job.id:
      state.endOpening(i, job.state, job.error)
      return
  for i, p in state.closing:
    if p.job == job.id:
      let path = p.path
      let name = path.extractFilename
      if job.state == jsDone and not p.quiet: state.log.add(sevInfo, name, "Closed " & name & ".")
      state.release(move state.closing[i].session) # nothing reads it now
      state.closing.delete(i)
      state.showHeldBack(path)
      return
  let old = state.oldScans.find(job.id)
  if old >= 0: # replaced by a newer listing: nothing to say
    state.oldScans.delete(old)
    return
  if job.id == state.kindJob:
    state.kindJob = NoJob
    if job.state == jsDone:
      state.startKinds() # the files it left, and those listed or changed meanwhile
      # the next one goes on with the folder: the Jobs window keeps a row for the newest only
      if state.kindJob != NoJob: discard state.jobs.remove(job.id)
    return
  if job.id == state.files.job:
    state.files.scanning = false
    state.files.job = NoJob
    case job.state
    of jsFailed:
      let (tried, instead) = state.lastFolderTried
      state.lastFolderTried = ("", "")
      if instead.len > 0 and state.files.title == tried:
        # the folder listed last is gone: the project's data folder is listed in its place
        state.startListing(@[instead], instead, "", state.listedBy)
        return
      state.files.error = job.error
      # The folder listed last, gone since (a drive not there at start): said, not an error.
      let severity = if job.id == state.quietScan: sevInfo else: sevError
      state.log.add(severity, "files", "Cannot list " & state.files.title & ": " & job.error &
        ".")
    of jsCancelled: state.files.error = "the listing was stopped before the end"
    else: discard
    inc state.files.revision
    return
  case job.state
  of jsFailed:
    if not carriedEnd: state.log.add(sevError, "jobs", job.spec.title & " failed: " & job.error)
    if job.spec.lane == jlBackground:
      state.notify(sevError, job.spec.title & " failed: " & job.error)
  of jsCancelled:
    if not carriedEnd: state.log.add(sevInfo, "jobs", job.spec.title & " was cancelled.")
  of jsDone:
    if job.spec.lane == jlBackground and not job.spec.auto:
      state.log.add(sevInfo, "jobs", job.spec.title & " is done.")
      state.notify(sevInfo, job.spec.title & " is done.")
  of jsQueued, jsRunning: discard

func chosenSignature(c: SignatureChoice; kind: SignatureKind): SignatureChoice =
  ## `c` with the interval resolved, as a decoded session states it.
  result = c
  if result.intervalUs <= 0: result.intervalUs = defaultIntervalUs(kind)

proc preparedAsWanted(state: AppState; path: string): bool =
  ## Whether the file prepared was decoded as `path` opens now: a signature file with the
  ## options and the pair that its open would give it (the list's choice may have changed, or a
  ## `.dat` have been found, since).
  let s = state.prepared.session
  if not s.isSignature: return true
  s.signature.choice == chosenSignature(state.openChoiceOf(path).signature, s.signature.kind) and
    s.signature.pair == state.pairArgOf(path).path

proc preparedCurrent(state: AppState): bool =
  ## Whether the file prepared is as the folder's watch saw it last: steady,
  ## with the size and time it was opened with.
  let s = state.prepared.session
  let e = state.files.find(s.path)
  e >= 0 and state.files.entries[e].status == fsSteady and
    state.files.entries[e].size == s.size and state.files.entries[e].modified == s.modified

proc showPath(state: var AppState; k: int; path: string; gather = 0; follow = false;
    by: CommandOrigin; asked = OpenChoice(); forced = false) =
  ## Shows the file at `path` (canonical) in `panels[k]`, in place of the
  ## one it shows, as `by` asked: at once when it is open, else once an open
  ## job opened it (at `gather`; with `follow`, only if it is whole). With
  ## `forced`, that open uses `asked` rather than the choice already in
  ## force. An open started earlier for this panel and another file is no
  ## longer wanted: it is cancelled, and dropped if it comes all the same;
  ## so is the wait to show a changed file again. A derived session's key
  ## is the file on disk: it is never opened or watched as a path.
  let path = diskOf(path)
  let panel = state.panels[k].id
  for o in state.opening.mitems:
    if o.panel == panel and o.path != path and not o.unwanted:
      o.unwanted = true
      discard state.jobs.cancel(o.job) # queued: never runs; running: asked to stop
  state.reopens.keepItIf(it.panel != panel or it.path == path)
  if panel == MainPanel: state.choose(path)
  if panel == MainPanel and state.correlateOn and state.derivedShown(path):
    let oi = state.originIndex(path)
    if oi >= 0: state.startCorrelate(oi, keepView = true)
    else: state.openHeld(path)
    return
  var i = -1
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: i = j
  if i >= 0:
    if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, gather)
    if panel == MainPanel and state.correlateOn:
      state.startCorrelate(i, keepView = false)
  else:
    var o = -1
    for j, p in state.opening:
      if p.path == path and not p.unwanted:
        let info = state.jobs.info(p.job)
        if info.isNone or info.get.state != jsCancelled: o = j
    if o >= 0:
      state.opening[o].panel = panel
      if state.opening[o].reopened: state.opening[o].revived = true
      if not follow: state.opening[o].follow = false # the user's own choice: shown as it is
      if keeps(by): state.opening[o].by = by # the user asked for it too
    elif not forced and not state.prepared.session.isNil and state.prepared.session.path == path and
        state.preparedCurrent() and path notin state.openChoices and
        state.preparedAsWanted(path):
      # Opened already, in the background, and not changed since: shown at once.
      let job = state.prepared.job
      var s = move state.prepared.session
      state.prepared = (NoJob, nil)
      state.opening.add Pending(job: job, path: path, panel: panel, gather: gather,
        follow: follow, by: by)
      state.adopt(s, job)
      state.opening.keepItIf(it.job != job)
    else:
      if not state.prepared.session.isNil and state.prepared.session.path == path:
        state.release(move state.prepared.session) # changed since it was prepared
        state.prepared = (NoJob, nil)
      let job = state.jobs.submit(JobSpec(title: "Open " & path.extractFilename,
        lane: jlInteractive, reads: @[path]), openFileWork(path, state.inbox.poster,
        indexCacheFile(state.indexCache, path), whole = follow, lines = state.settings.join,
        choice = if forced: asked else: state.openChoiceOf(path),
        pair = state.pairArgOf(path), place = state.placeOfSurvey(path)))
      state.opening.add Pending(job: job, path: path, panel: panel, gather: gather,
        follow: follow, by: by)

proc showListedShot(state: var AppState; cmd: Command): bool =
  ## `ckShowPoints` on a survey source no open file's trace was recorded at:
  ## the main panel shows the record a listed file holds of its shot (opened
  ## first, as the user's click asked): the latest (the first listed), or
  ## the one of file `cmd.shotPath`; false when no listed file has one.
  let k = state.findPanel(MainPanel)
  for p in cmd.points:
    let places = state.shots.shotsAt(p)
    if places.len > 0 and k >= 0:
      var chosen = 0
      if cmd.shotPath.len > 0:
        let wanted = canonical(cmd.shotPath)
        for j in countdown(places.high, 0):
          if places[j].path == wanted: chosen = j
      let (path, gather, _) = places[chosen]
      var i = -1
      for j, s in state.sessions:
        if s.path == path: i = j
      if i >= 0:
        let g = clamp(gather, 0, max(0, state.sessions[i].gathers.high))
        if state.shownFile(k) != i: state.showReplacing(k, state.sessions[i].id, g)
        else: state.show(MainPanel, state.sessions[i].id, g)
      else:
        state.jump = ("", -1, -1)
        state.showPath(k, path, gather, by = cmd.origin)
      return true
  false

func includesSubfolders*(state: AppState): bool =
  ## Whether the file list lists the subfolders' files too: the open project's
  ## choice (the session overlay when one is set), else the settings'.
  if state.project.dir.len > 0:
    if state.subfolderOverlay.on: state.subfolderOverlay.value
    else: state.project.doc.includeSubfolders
  else: state.settings.files.subfolders

proc startListing(state: var AppState; paths: seq[string]; title, folder: string;
    by: CommandOrigin) =
  ## Lists the files `paths` (canonical) name in the file list, in place of
  ## what it listed, as `by` asked: a scan on the background lane
  ## (`scanWork`). The file chosen stays chosen.
  if state.files.job != NoJob:
    discard state.jobs.cancel(state.files.job)
    state.oldScans.add state.files.job # it ends quietly
  if state.kindJob != NoJob:
    discard state.jobs.cancel(state.kindJob)
    state.oldScans.add state.kindJob
    state.kindJob = NoJob
  state.watch.unwatch() # until the scan is done
  state.listedBy = by
  if folder != state.files.folder:
    state.sigChoices = [SignatureChoice(), SignatureChoice()] # (for this listing only)
    state.pairAnswers.clear()
  let gen = state.files.gen + 1
  let recursive = state.includesSubfolders
  state.files = FileList(title: title, folder: folder, asked: paths, scanning: true, gen: gen,
    recursive: recursive, chosen: state.files.chosen, revision: state.files.revision + 1)
  state.files.job = state.jobs.submit(JobSpec(title: "List the files in " &
    (if folder.len > 0: folder.extractFilename else: title), lane: jlBackground),
    scanWork(gen, paths, state.inbox.poster, recursive))

proc openPair(state: var AppState; cmd: Command) =
  ## `ckOpenPair`: shows the other file of a signature file's sweep in the panel, in place of
  ## the one it shows (a click in Files does the same: the selection follows, and the partner's
  ## own offer leads back). When the list does not know the partner, a background job looks for
  ## it (`findPairWork`) and the partner is shown when it is found.
  let k = state.findPanel(cmd.panel)
  if k < 0:
    state.ignore(cmd, $cmd.panel & " does not exist")
    return
  var path = if cmd.path.len > 0: canonical(cmd.path) else: ""
  if path.len == 0:
    let i = state.shownFile(k)
    if i >= 0: path = state.sessions[i].path
  if path.len == 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
    return
  let kind = state.signatureKindOfPath(path)
  if kind == sgNone:
    state.ignore(cmd, path.extractFilename & " is not a vibrator signature file")
    return
  let partner = state.partnerOf(path)
  if partner.len > 0:
    state.jump = ("", -1, -1)
    if cmd.panel == MainPanel: state.showFound = NoPanel
    state.showPath(k, partner, by = cmd.origin)
  elif state.pairSearch.job != NoJob and state.pairSearch.path == path:
    discard # the search for it is running
  else:
    if state.pairSearch.job != NoJob: discard state.jobs.cancel(state.pairSearch.job)
    let job = state.jobs.submit(JobSpec(title: "Look for the " &
      (if kind == sgDat: ".vib" else: ".dat") & " of " & path.extractFilename,
      lane: jlBackground, reads: @[path]), findPairWork(path, state.inbox.poster))
    state.pairSearch = (job, path, cmd.panel, cmd.origin)

proc takePaired(state: var AppState; m: sink Msg) =
  ## What a search for a file's partner found: kept, so that every offer and the Summary say
  ## it, and the partner shown in the panel that asked when one was found; else said once.
  if state.pairSearch.job != m.job: return # a search replaced since
  let (panel, by) = (state.pairSearch.panel, state.pairSearch.by)
  state.pairSearch = (NoJob, "", NoPanel, coWindow)
  state.pairAnswers[m.pairFor] = PairAnswer(partner: m.pairPath, info: m.pairInfo,
    words: m.pairWords, candidates: m.pairCandidates, looked: m.pairLooked)
  if m.pairPath.len > 0:
    state.pairAnswers[m.pairPath] = PairAnswer(partner: m.pairFor, info: m.pairSelf)
    let k = state.findPanel(panel)
    if k >= 0:
      state.jump = ("", -1, -1)
      if panel == MainPanel: state.showFound = NoPanel
      state.showPath(k, m.pairPath, by = by)
  else:
    state.log.add(sevInfo, m.pairFor.extractFilename, m.pairWords)

proc refreshPairs(state: var AppState) =
  ## Pairs the listed signature files again (`pairSweeps`: sorted by time, two pointers). Run on
  ## the UI thread when a scan ends and when the watch adds, removes or changes a signature
  ## file: at most `MaxTreeFiles` entries, a few milliseconds, no file read.
  template f: untyped = state.files
  var keys: seq[PairKey] = @[]
  for e in f.entries:
    if e.kind in SignatureFileKinds and e.sweep.problem.len == 0:
      keys.add pairKeyOf(e.path, e.sweep)
  let r = pairSweeps(keys)
  if r.pairs != f.pairs or r.notes != f.pairNotes:
    f.pairs = r.pairs
    f.pairNotes = r.notes
    inc f.pairsRev
    inc f.revision

proc takeKinds(state: var AppState; m: sink Msg) =
  ## The kinds a job read: each is kept for the entry it was read for, unless that file changed
  ## meanwhile (the watch asks for it again).
  if m.kindsGen != state.files.gen or m.kindsVendors != state.vendor.gen:
    return # a listing, or the vendor maps, replaced since
  template f: untyped = state.files
  for a in m.kinds:
    let i = f.find(a.path)
    if i >= 0 and f.entries[i].size == a.size and f.entries[i].modified == a.modified:
      template e: untyped = f.entries[i]
      e.kindState = a.state
      if a.state == ksKnown:
        e.recording = a.kind
        e.traceOrder = a.order
      # (an open file's own document, once it took one, says what it is treated as)
      let r = state.rememberedAt(a.path)
      # (and once its hash says no document is its own, none is: `takeHashed`)
      if r < 0 or state.remembered[r].state notin {rsNew, rsConfirmed}:
        state.loadTreat(a.path, a.treat, a.treatUnconfirmed)
      state.showTreat(e)
      f.changedAt(i)
      state.kindCache.remember(a, m.kindsVendors, f)

proc takeVendorFields(state: var AppState; m: sink Msg) =
  ## The vendor fields a job listed for an open file: kept, unless the maps were loaded again
  ## or the file closed meanwhile.
  if m.vendorFields.vendors != state.vendor.gen or
      state.findSession(m.vendorFields.session) < 0:
    return
  state.vfLists.keepItIf(it.session != m.vendorFields.session)
  state.vfLists.add move m.vendorFields

proc takeListed(state: var AppState; m: sink Msg) =
  ## What a scan found for the file list; shows the first file found (or the
  ## file named) when asked to.
  if m.listGen != state.files.gen: return # a listing replaced since
  template f: untyped = state.files
  if m.listProject.len > 0: # a project's folder, named as a folder: the project opens
    f.scanning = false
    inc f.revision
    state.openProject(m.listProject, state.listedBy)
    return
  if m.listFolder.len > 0:
    f.folder = m.listFolder
    f.title = m.listFolder
    state.change(state.listedBy, st): st.recentFolders.addRecent(m.listFolder, MaxRecent)
    if state.project.dir.len > 0 and keeps(state.listedBy) and not state.project.readOnly:
      let text = state.project.lastFolderText(m.listFolder)
      if text.len > 0 and text != state.project.doc.lastFolder:
        state.project.doc.lastFolder = text # the project opens on it again
        state.projectChanged()
  for e in m.listed:
    if e.kind.isSurvey and e.path in state.loadNamed: state.loadSurvey(e.path, quiet = true)
  f.looked = max(f.looked, m.listVisited)
  if m.listCapped: f.capped = true
  f.merge(m.listed)
  f.others += m.others
  f.unreadable += m.unreadable
  f.subfolders += m.subfolders
  if m.listDone:
    f.scanning = false
    state.refreshPairs()
    # Watched from what the scan found: a folder listed, or the files chosen.
    let paths = if f.folder.len > 0: @[f.folder] else: f.asked
    state.folderWatch.watch(f.gen, paths, move m.listLooked, f.recursive)
  inc f.revision
  state.startKinds()
  if state.showFound != NoPanel:
    var target = m.listChosen # (an open job finds it a survey file, if it is one)
    for e in f.entries:
      if target.len == 0 and e.kind.isSeismic: target = e.path
    if target.len > 0 or m.listDone:
      let k = state.findPanel(state.showFound)
      state.showFound = NoPanel
      if k >= 0 and target.len > 0: state.showPath(k, target, by = state.listedBy)

func newerSameController(f: FileList; e: FileEntry): bool =
  ## Whether a `.dat` of the same controller with a later trigger is listed: the controller
  ## has moved on, so a stopped recording of it will not be written to again.
  for o in f.entries:
    if o.kind == fkDat and o.sweep.problem.len == 0 and o.sweep.controller == e.sweep.controller and
        o.sweep.triggerNs > e.sweep.triggerNs:
      return true

proc followable(state: var AppState; e: FileEntry): bool =
  ## Whether "Follow the latest" may show `e` now, beyond what every file needs (new, steady,
  ## not shown yet). A signature file is shown only when its sweep is whole, or is a stopped
  ## `.dat` that will not grow: a newer `.dat` of its controller is listed, or it has stayed as
  ## it is for `StoppedShowAfter`. A `.vib` cut inside a frame, or a file its library refuses,
  ## waits (it is tried again once it has changed).
  if e.kind notin SignatureFileKinds: return true
  if not state.settings.files.listSignatureFiles or e.sweep.problem.len > 0: return false
  if e.sweep.complete: return true
  if e.kind != fkDat: return false
  if state.files.newerSameController(e): return true
  if e.steadySince != MonoTime() and fs.now() - e.steadySince >= StoppedShowAfter: return true
  state.stoppedWaiting = true # (nothing will say when the time is up: asked again each frame)

func followKey(e: FileEntry): int64 =
  ## How new a file is for "Follow the latest": a signature file by its trigger (the copy's or
  ## the radio transfer's modification time says nothing), any other by its modification time.
  if e.kind in SignatureFileKinds: sweepKey(e)
  else: int64(e.modified.toUnix) * 1_000_000_000 + e.modified.nanosecond

proc followNewest(state: var AppState) =
  ## With "Follow the latest": shows in the main panel the newest file that
  ## appeared since the folder was listed and is steady, unless it was
  ## followed already (each is shown once, so a file the user stepped away
  ## from is not forced back), failed to open, or is older than the file
  ## followed last (new files that came with a newer one are not shown one
  ## after another, back in time, as the looks go on). A signature file is the newest by
  ## its trigger, and a stopped recording is shown by the rule of `followable`.
  if not state.settings.files.followLatest: return
  template f: untyped = state.files
  state.stoppedWaiting = false
  var best = -1
  for i, e in f.entries:
    if e.kind.isSeismic and e.isNew and e.status == fsSteady and e.path != f.chosen and
        e.path notin state.followed and e.path notin f.failed and
        followKey(e) > state.followedUpTo and state.followable(e) and
        (best < 0 or followKey(e) >= followKey(f.entries[best])):
      best = i
  let k = state.findPanel(MainPanel)
  if best >= 0 and k >= 0:
    let path = f.entries[best].path
    state.followed.incl path
    state.followedUpTo = followKey(f.entries[best])
    state.showPath(k, path, follow = true, by = coWindow) # the user's own setting

proc showAgain(state: var AppState; path: string) =
  ## Shows `path` again in the panels that wait for it (`reopens`).
  var waiting: seq[Reopen]
  for r in state.reopens:
    if r.path == path: waiting.add r
  state.reopens.keepItIf(it.path != path)
  var held = false
  for r in waiting:
    if r.held:
      held = true
      continue
    let k = state.findPanel(r.panel)
    if k >= 0: state.showPath(k, path, r.gather, by = state.openedBy.getOrDefault(path))
  if held: state.openHeld(path)

proc reopen(state: var AppState; i: int; now: bool) =
  ## Open file `sessions[i]` changed on disk: its panels let it go at once
  ## (keeping their display and view), and show it again, opened anew, now,
  ## or with `now` false once it stops changing. A derived view is not a
  ## file on disk: the origin is opened again.
  if state.sessions[i].derived:
    let path = state.sessions[i].diskPath
    var oi = -1
    for j, x in state.sessions:
      if not x.derived and x.diskPath == path: oi = j
    if oi >= 0: state.reopen(oi, now)
    return
  let s = state.sessions[i]
  let path = s.diskPath
  let held = state.correlateOn and state.derivedShown(path)
  for k in 0 ..< state.panels.len:
    template p: untyped = state.panels[k]
    if p.layers.len > 0 and p.layers[0].shows(s.id):
      if held and p.id == MainPanel: continue
      state.reopens.add Reopen(path: path, panel: p.id, gather: p.layers[0].source.gather)
  if held:
    state.reopens.add Reopen(path: path, panel: MainPanel, held: true)
  state.closeSession(i, quiet = true, keepLayers = true)
  if now: state.showAgain(path)

proc reopenWith(state: var AppState; path: string; choice: OpenChoice; by: CommandOrigin) =
  ## "Reopen with options": `path` (canonical) opened anew with `choice`,
  ## which its later opens this run take too, in the panels that show it
  ## (keeping their display, view and record), or in the main panel when
  ## none does. The new open runs first, on the open job; it takes the open
  ## file's place only when it opened with traces (`adopt`), keeping the
  ## selection, the geometry join and the windows of the traces when it has
  ## as many. Else the file stays as it was, and so does its choice: the
  ## choice is written only once the new open is taken in, so a reopen that
  ## is superseded or cancelled leaves the one that was in force. An open
  ## of it under way is no longer wanted.
  let name = path.extractFilename
  for o in state.opening.mitems:
    if o.path == path and not o.unwanted:
      o.unwanted = true
      discard state.jobs.cancel(o.job)
  if not state.prepared.session.isNil and state.prepared.session.path == path:
    state.release(move state.prepared.session) # opened with the options before
    state.prepared = (NoJob, nil)
  var i = -1
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: i = j
  if i < 0:
    let k = state.findPanel(MainPanel)
    if k >= 0:
      state.showPath(k, path, by = by, asked = choice, forced = true)
      if state.opening.len > 0 and state.opening[^1].path == path:
        template o: untyped = state.opening[^1]
        (o.reopened, o.tried) = (true, choice)
    return
  let id = state.sessions[i].id
  var panel = NoPanel
  var gather = 0
  for p in state.panels:
    if panel == NoPanel and p.layers.len > 0 and p.layers[0].shows(id):
      (panel, gather) = (p.id, p.layers[0].source.gather)
  if keeps(by): state.openedBy[path] = by
  let job = state.jobs.submit(JobSpec(title: "Open " & name, lane: jlInteractive,
    reads: @[path]), openFileWork(path, state.inbox.poster, indexCacheFile(state.indexCache, path),
    whole = false, lines = state.settings.join, choice = choice, pair = state.pairArgOf(path),
    place = state.placeOf(path)))
  state.opening.add Pending(job: job, path: path, panel: if panel == NoPanel: MainPanel
    else: panel, gather: gather, by: by, reopened: true, tried: choice, replacesOpen: true)

proc dropKeys(state: var AppState; session: SessionId) =
  ## The keys of open file `session` hold a survey's coordinates (a join): the
  ## file is read again, so that its traces have its own. A file a panel
  ## shows is opened anew and takes its place (`reopenWith`: its selection and
  ## windows stay); another is closed. The file on disk is not changed.
  let i = state.findSession(session)
  if i >= 0:
    let s = state.sessions[i]
    var shown = false
    for p in state.panels:
      if p.layers.len > 0 and p.layers[0].shows(s.id): shown = true
    if s.derived:
      var oi = -1
      for j, x in state.sessions:
        if not x.derived and x.diskPath == s.diskPath: oi = j
      if oi >= 0: state.dropKeys(state.sessions[oi].id)
    elif shown: state.reopenWith(s.diskPath, state.openChoiceOf(s.diskPath), coWindow)
    else: state.closeSession(i, quiet = true)

proc clearSurvey(state: var AppState; cmd: Command) =
  ## `ckClearSurvey`: the survey is taken away wherever it is held. An import
  ## under way is cancelled, and nothing of it is applied later. The files
  ## joined are read again (`dropKeys`), the survey files go off the map, and
  ## the project open forgets its survey (its document, and on a job its
  ## copies and `survey.bin`), so that it does not come back at the next open.
  template p: untyped = state.project
  let keptInProject = state.inProject and (p.doc.hasSurvey or p.doc.hasImport)
  let why = state.clearSurveyRefusal(cmd.origin)
  if not state.surveyInEffect: state.ignore(cmd, "no survey is imported")
  elif why.len > 0: state.ignore(cmd, why)
  else:
    state.dropAutoO() # the O file being made is not wanted any more
    # An import under way: cancelled, and what its job does after this is undone.
    if state.joining.job != NoJob:
      state.joining.cleared = true
      discard state.jobs.cancel(state.joining.job)
    elif state.importing:
      for job in state.joining.loads:
        discard state.jobs.cancel(job)
        state.droppedLoads.add job
      state.joining = Joining()
    # The project's survey.
    if state.inProject:
      if p.surveyJob != NoJob: discard state.jobs.cancel(p.surveyJob)
      if p.originalsJob != NoJob: discard state.jobs.cancel(p.originalsJob)
      p.surveyJob = NoJob
      p.originalsJob = NoJob
      p.originals.setLen 0
      p.offer = false
      p.geometry = nil
      p.joinSurvey = JoinSurvey()
      p.queue.setLen 0
      p.survey = srNone
      p.surveyNote = ""
      p.restoreMs = 0
      p.rebuilding = false
      p.layersAfterKeep = false
      if keptInProject:
        p.doc.survey.setLen 0
        p.doc.importing.setLen 0
        p.doc.notes.setLen 0
        p.doc.units = JoinUnits()
        p.doc.imported = Time()
        p.doc.store = StoreInfo()
        state.projectChanged()
        discard state.jobs.submit(JobSpec(title: "Remove the survey from the project",
          lane: jlBackground, exclusive: @[p.dir.partOf(SurveyFolder)]),
          clearSurveyWork(p.dir))
        state.submitSurveyClear()
      inc p.revision
    # The files joined: read again, with their own coordinates. Not the one an
    # import under way will undo when its job ends.
    var joined: seq[SessionId]
    for j in state.joins: joined.add j.session
    state.joins.setLen 0
    # The map's survey files.
    var ids: seq[SurveyLayerId]
    for i in 0 ..< state.survey.layers.len:
      if state.survey.layers[i].origin == loSurveyFile: ids.add state.survey.layers[i].id
    for id in ids: discard state.survey.remove(id)
    state.resetDerived()
    state.followMap()
    for id in joined: state.dropKeys(id)
    for s in state.sessions: # the records are checked against no survey now
      if s.id notin joined and state.joinedRelations(s.id) < 0: state.checkRecords(s)
    state.joinReport = JoinReport(serial: state.joinReport.serial + 1, session: NoSession,
      outcome: joNone, words: @["The survey was removed: the traces show their own file's " &
      "coordinates again."])
    state.log.add(sevInfo, "survey", "The survey was removed" & (if joined.len > 0:
      ": " & plural(joined.len, "open file") & " read again, with its own coordinates" else: "") &
      (if keptInProject: "; the project " & p.doc.name & " keeps no survey now" else: "") & ".")

proc onDisk(state: var AppState; w: WatchedFile) =
  ## What the watch saw of a file that is open, or that a panel waits for:
  ## a file another program changed is opened again once it stops changing,
  ## and one it cut short is let go of at once, so nothing reads past its new
  ## end (which would end the program); a file removed or renamed stays shown
  ## as it was read.
  let name = w.path.extractFilename
  var i = -1
  for j, s in state.sessions:
    if not s.derived and s.diskPath == w.path: i = j
  if i >= 0:
    let s = state.sessions[i]
    if not w.exists:
      if state.onDiskSaid.getOrDefault(w.path) != "gone":
        state.onDiskSaid[w.path] = "gone"
        state.log.add(sevWarning, name, name & " was removed or renamed while it was open: " &
          "it stays shown as it was read.")
    elif w.size != s.size or w.modified != s.modified:
      let cut = w.size < s.size
      if cut:
        state.log.add(sevWarning, name, name & " was cut short by another program while it " &
          "was open (" & $s.size & " bytes, now " & $w.size & "), so it is no longer read: " &
          "reading past its new end would stop viewSEG. It is shown again once it stops " &
          "changing.")
        state.reopen(i, now = not w.changing)
      elif not w.changing:
        state.log.add(sevInfo, name, name & " changed on disk (" & $s.size & " bytes, now " &
          $w.size & "): it is shown again as it is now.")
        state.reopen(i, now = true)
      elif state.onDiskSaid.getOrDefault(w.path) != "changing":
        state.onDiskSaid[w.path] = "changing"
        state.log.add(sevInfo, name, name & " is being changed by another program: it is " &
          "shown again once it stops changing.")
  elif w.exists and not w.changing and state.reopens.anyIt(it.path == w.path):
    state.showAgain(w.path)

proc takeWatched(state: var AppState; m: sink Msg) =
  ## What a look at the folder found: files that appeared (marked new),
  ## changed (marked as being written until they stop), stopped changing or
  ## went; then the open files' changes, and "Follow the latest".
  template f: untyped = state.files
  let listing = m.watchGen != 0 and m.watchGen == f.gen
  if m.problemChanged and listing:
    if m.watchProblem.len > 0:
      state.log.add(sevWarning, "files", "Cannot look at the folder now: " & m.watchProblem &
        ". The list keeps what it had; the folder is looked at again until it can be read.")
    else:
      state.log.add(sevInfo, "files", "The folder " & f.title & " can be looked at again.")
  # Files gone and new are taken out and put in after the look's changes:
  # one by one when they are few, else in one pass (`replaceEntries`), as
  # one by one each moves every entry after it.
  var gone: seq[int]
  var fresh: seq[FileEntry]
  var sweepsChanged = false # a signature file came, went or changed: the pairs are made again
  for w in m.watched:
    if listing and w.listed:
      let i = f.find(w.path)
      if w.kind in SignatureFileKinds: sweepsChanged = true
      if not w.exists:
        if i >= 0:
          gone.add i
          sweepsChanged = sweepsChanged or f.entries[i].kind in SignatureFileKinds
        let failed = f.failed.find(w.path)
        if failed >= 0: f.failed.delete(failed)
      elif i < 0:
        if w.kind != fkUnknown:
          fresh.add FileEntry(path: w.path, name: w.path.extractFilename,
            folder: if f.recursive: f.folder.folderOf(w.path) else: "", kind: w.kind, size: w.size,
                modified: w.modified,
            status: (if w.changing: fsWriting else: fsSteady), isNew: true, sweep: w.sweep,
            steadySince: (if w.changing: MonoTime() else: fs.now()))
      else:
        template e: untyped = f.entries[i]
        let same = e.size == w.size and e.modified == w.modified
        if not same: e.kindState = ksUnread # its traces may have changed: read again
        e.size = w.size
        e.modified = w.modified
        if w.kind in SignatureFileKinds: e.sweep = w.sweep
        if w.changing: e.steadySince = MonoTime()
        elif e.steadySince == MonoTime(): e.steadySince = fs.now()
        if w.changing:
          e.status = fsWriting
          state.followed.excl w.path # a file that changed is followed again once whole
          let failed = f.failed.find(w.path) # and may open now
          if failed >= 0: f.failed.delete(failed)
        elif e.status == fsWriting or not same:
          e.status = fsSteady # (steady and the same: an incomplete file stays marked)
        f.changedAt(i)
    state.onDisk(w)
  if gone.len + fresh.len > ManyChanges:
    f.replaceEntries(gone, move fresh)
  else:
    gone.sort(Descending) # each index as it is before those after it go
    for i in gone: f.removeAt(i)
    for e in fresh.mitems: discard f.insertEntry(move e)
  if sweepsChanged: state.refreshPairs()
  state.startKinds()
  state.followNewest()

proc goToGather(state: var AppState; cmd: Command) =
  ## Shows gather `cmd.gather` of the file in layer 0 of `cmd.panel`.
  let k = state.findPanel(cmd.panel)
  if k < 0:
    state.ignore(cmd, $cmd.panel & " does not exist")
    return
  let shown = if state.panels[k].layers.len > 0: state.panels[k].layers[0].source
              else: LayerSource(kind: lsGenerated)
  let i = if shown.kind == lsRecord: state.findSession(shown.file) else: -1
  if i < 0:
    state.ignore(cmd, $cmd.panel & " shows no file")
  elif cmd.gather notin 0 ..< state.sessions[i].gathers.len:
    let s = state.sessions[i]
    state.ignore(cmd, "there is no gather " & $cmd.gather & ": " & s.name & " has " &
      plural(s.gathers.len, "gather") & ", from 0")
  elif cmd.gather != shown.gather:
    state.show(cmd.panel, shown.file, cmd.gather)

proc editTraces(state: var AppState; cmd: Command) =
  ## `ckEdit`, `ckReverseAll`, `ckUndoEdit`, `ckRedoEdit`, `ckClearEdits`
  ## on the file `cmd.panel` shows: a step of its history, kept with the
  ## file when `keeps(cmd.origin)` (an agent's is shown for the session
  ## only); the panels that show a gather the step touches make their
  ## view's tiles again.
  let k = state.findPanel(cmd.panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if k < 0:
    state.ignore(cmd, $cmd.panel & " does not exist")
    return
  if i < 0:
    state.ignore(cmd, $cmd.panel & (if cmd.kind == ckReverseAll: " shows nothing"
      else: " shows no file"))
    return
  let s = state.sessions[i]
  if s.gathered:
    state.ignore(cmd, GatherReadOnly)
    return
  if state.refusesEdits(cmd, s.diskPath): return
  let keep = keeps(cmd.origin)
  var changed = EditStep()
  var said = ""
  template e: untyped = state.edits.mgetOrPut(state.keyOf(s.path), FileEdits())
  case cmd.kind
  of ckEdit:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    var n = 0
    if traces.len > 0 and not cmd.on and (cmd.alsoDrop != {} or cmd.alsoFilter or
        cmd.alsoShift):
      var kinds = cmd.alsoDrop
      kinds.incl cmd.edit
      n = e.dropEdits(traces, kinds, cmd.alsoFilter, keep, shifts = cmd.alsoShift)
    elif traces.len > 0:
      n = e.change(cmd.edit, traces, cmd.on, keep)
    if n > 0:
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckOwnFilter:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    let n = if cmd.on: e.setOwnFilters(traces, bounded(OwnFilter(spec: cmd.processing,
      place: cmd.filterPlace)), keep)
            else: e.clearOwnFilters(traces, keep)
    if n > 0:
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckTimeShift:
    var traces: seq[int]
    for t in cmd.edited:
      if t in s: traces.add t - s.base
    if cmd.edited.len == 0: state.ignore(cmd, "no trace was named")
    elif traces.len < cmd.edited.len:
      state.ignore(cmd, plural(cmd.edited.len - traces.len, "trace") & " of " &
        $cmd.edited.len & " are not in " & s.name)
    var dt = 0.0
    if state.panels[k].laidOut and not state.panels[k].layout.noInterval:
      dt = state.panels[k].layout.dtMs
    if not (dt > 0) and traces.len > 0 and s.filePtr != nil:
      let f = s.filePtr
      for t in traces:
        if t in 0 ..< f[].len and isSeismic(f[].index, t):
          let us = f[].sampleIntervalUs(t)
          if us > 0 and us < Inf:
            dt = us / 1000.0
            break
    if traces.len > 0 and cmd.on and not shiftStorable(cmd.ms):
      state.ignore(cmd, shiftRefusal(cmd.ms))
    elif traces.len > 0 and cmd.on and not (dt > 0):
      state.ignore(cmd, "the sample interval is not known")
    elif traces.len > 0:
      let n = if cmd.on: e.setTimeShifts(traces, cmd.ms, dt, keep)
              else: e.clearTimeShifts(traces, keep)
      let snapped = if cmd.on: e.shiftOf(traces[0]) else: 0.0
      let text = if snapped == trunc(snapped) and abs(snapped) < 1e15: $int64(snapped)
                 else: formatFloat(snapped, ffDecimal, 3)
      said = "Shifted " & plural(traces.len, "trace") & " by " & text & " ms."
      if n > 0:
        changed = e.nextUndo
  of ckReverseAll:
    if e.setAllReversed(cmd.reverse, keep):
      changed = e.nextUndo
      said = describe(changed).capitalizeAscii & "."
  of ckUndoEdit:
    if state.keyOf(s.path) in state.edits: changed = state.edits[state.keyOf(s.path)].undo(keep)
    said = if changed.kind == skNone: "Nothing to undo."
           else: "Undone: " & describe(changed) & "."
  of ckRedoEdit:
    if state.keyOf(s.path) in state.edits: changed = state.edits[state.keyOf(s.path)].redo(keep)
    said = if changed.kind == skNone: "Nothing to redo."
           else: "Redone: " & describe(changed) & "."
  of ckClearEdits:
    if state.keyOf(s.path) in state.edits and state.edits[state.keyOf(s.path)].clearAll(keep):
      changed = state.edits[state.keyOf(s.path)].nextUndo
      said = "All edits cleared: the traces are shown as the file has them (Edit > Undo, " &
        "Ctrl+Z, brings the edits back)."
    else: said = "No edits to clear."
  else: discard
  if said.len > 0:
    state.log.add(sevInfo, s.name, said & (if keep or changed.kind == skNone: ""
      else: " (For this session only: an agent's change is not remembered with the file.)"))
  if changed.kind != skNone:
    state.editsChanged(s.diskPath, changed)

# ---------------------------------------------------------------- changes --

proc applyCommand(state: var AppState; cmd: Command)

proc retry(state: var AppState; k: int) =
  ## Opens or reads again what `panels[k]` waits for: a new open of the file
  ## it is to show (the one before, cancelled, is left by its lane when it
  ## does not answer), or a new reader for the file it shows.
  template p: untyped = state.panels[k]
  var at = -1
  for j, o in state.opening:
    if not o.unwanted and (o.panel == p.id or (o.panel == NoPanel and p.id == MainPanel)):
      at = j
  if at >= 0:
    let (path, gather, follow, by) = (state.opening[at].path, state.opening[at].gather,
      state.opening[at].follow, state.opening[at].by)
    state.opening[at].unwanted = true
    discard state.jobs.cancel(state.opening[at].job)
    state.log.add(sevInfo, path.extractFilename, "Opening " & path.extractFilename & " again.")
    state.showPath(k, path, gather, follow, by) # the same open: whoever asked for it
    return
  let shown = state.shownFile(k)
  if shown >= 0:
    if state.sessions[shown].file.readFailed:
      # A mapped file whose read failed reads as cut for as long as it is
      # mapped (parseSEG's guard): only a new open reads it again.
      state.log.add(sevInfo, state.sessions[shown].name, "Opening " &
        state.sessions[shown].name & " again: a read of it failed, and a mapped file " &
        "stays unread until it is opened again.")
      state.reopen(shown, now = true)
      return
    if not state.readers[k].isNil and state.readers[k].silentFor >= StallAfter:
      state.readers[k].abandon()
    state.newSource(k) # read again, at the same scales

proc prepareNext(state: var AppState) =
  ## Prepares the file the user is likely to step to next (`ckPrepare`), with
  ## "Prepare the next file" on (`Settings.files.prepareNext`): a background
  ## job opens it and reads its first view (`prepareWork`) once the main
  ## panel shows its own file with a tile (the drive is the user's first),
  ## and its session is kept unshown (`prepared`) until `showPath` takes it.
  ## What is no longer wanted is cancelled or closed. Only a listed seismic
  ## file of at most `MaxPrepareBytes`, not open, not opening, is prepared.
  let want = if state.settings.files.prepareNext: state.prepareWanted else: ""
  if state.preparing.job != NoJob and state.preparing.path != want:
    discard state.jobs.cancel(state.preparing.job) # its file is dropped if it comes
  if not state.prepared.session.isNil and state.prepared.session.path != want:
    state.release(move state.prepared.session) # nothing else has it
    state.prepared = (NoJob, nil)
  if want.len == 0 or want == state.prepareFailed or state.preparing.job != NoJob or
      not state.prepared.session.isNil:
    return
  if state.sessions.anyIt(it.path == want) or state.opening.anyIt(not it.unwanted) or
      want in state.openChoices: # (opened as its options say when it is shown)
    return
  let e = state.files.find(want)
  if e < 0 or not state.files.entries[e].kind.isSeismic or
      state.files.entries[e].status != fsSteady or state.files.entries[e].size > MaxPrepareBytes:
    return # (a file being written is opened when it is shown)
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.tiles[k].len == 0: return
  if state.files.entries[e].kind in SignatureFileKinds:
    # A signature file is decoded whole (there is no first view to read): the same open job as
    # a click's, with the options and the pair a click would give it.
    if state.files.entries[e].sweep.problem.len > 0: return
    let job = state.jobs.submit(JobSpec(title: "Prepare " & want.extractFilename,
      lane: jlBackground, auto: true, reads: @[want]), openSignatureWork(want,
      state.inbox.poster, state.openChoiceOf(want).signature, state.pairArgOf(want)))
    state.preparing = (job, want)
    return
  let r = state.panels[k].pending # the first view's read, as the next file is shown alike
  let job = state.jobs.submit(JobSpec(title: "Prepare " & want.extractFilename,
    lane: jlBackground, auto: true, reads: @[want]), prepareWork(want, state.inbox.poster,
    indexCacheFile(state.indexCache, want), r.first .. r.last, r.stride,
    r.firstSample ..< r.firstSample + r.samples))
  state.preparing = (job, want)

proc takePrepared(state: var AppState; s: sink Session; job: JobId) =
  ## The file a prepare job opened: kept unshown while it is still wanted,
  ## else closed (here, on this thread).
  if state.settings.files.prepareNext and s.path == state.prepareWanted and
      s.file.kind != skUnknown and not state.sessions.anyIt(it.path == s.path):
    state.prepared = (job, s)
  else:
    state.release(s)

proc retryListing(state: var AppState) =
  ## Lists the folder again: its listing, or the watch's look at it, did
  ## not answer. A look that does not answer leaves its thread to end on its
  ## own; a new watch takes over.
  template f: untyped = state.files
  if f.title.len == 0: return
  if state.watch.lookingFor >= StallAfter:
    state.watch.stop(getMonoTime()) # left: its memory stays with it
    state.watch = FolderWatch()
    state.watchOpen()
  let paths = if f.folder.len > 0: @[f.folder] else: f.asked
  state.log.add(sevInfo, "files", "Listing " & f.title & " again.")
  state.startListing(paths, f.title, f.folder, state.listedBy) # the same listing

proc apply*(state: var AppState; cmd: Command) =
  ## Carries out `cmd`. Anything slow it starts runs as a job; `drainInbox`
  ## takes in the result.
  assertUiThread()
  state.notKept = false
  state.applyCommand(cmd)
  state.followMap() # a layer went (a file closed, a survey file unloaded)
  state.relink()
  state.followHidden()
  state.followAux()
  state.followInspect()
  let followed = state.filesHeldByFollow()
  state.followSpectrum()
  state.followPlots()
  state.releaseFollowed(followed)
  state.followMapWork()
  state.followProject()
  state.followMoves()

const
  NeedProjectPatterns* = "Open or make a project to keep name patterns."
    ## said when a name pattern is saved, deleted or chosen with no project open
  ReadOnlyPatterns* = "The project is open read-only."
    ## said when the project open cannot be written

func namePatternCap*(): string =
  ## Why one more name pattern cannot be kept.
  "at most " & $MaxOutputPatterns & " name patterns are kept; delete one first"

func noNamePattern*(name: string): string =
  ## Why a label that names nothing cannot be deleted or chosen.
  "no name pattern is named \"" & name & "\""

func findPattern(patterns: openArray[OutputPattern]; name: string): int =
  # The pattern whose label matches `name`, spaces stripped, case ignored.
  # -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, p in patterns:
    if cmpRunesIgnoreCase(p.name, want) == 0: return i
  -1

proc patternHoldOf(doc: ProjectDoc): CatalogHold[OutputPattern] =
  result.items = doc.outputPatterns
  result.itemLater = doc.outputPatternLater
  result.restLater = doc.outputPatternsLater
  result.chosen = doc.outputPattern
  result.has = doc.hasOutputPatterns

proc textHoldOf(doc: ProjectDoc): CatalogHold[OutputText] =
  result.items = doc.outputTexts
  result.itemLater = doc.outputTextLater
  result.restLater = doc.outputTextsLater
  result.chosen = doc.outputText
  result.has = doc.hasOutputTexts

proc binaryHoldOf(doc: ProjectDoc): CatalogHold[OutputBinary] =
  result.items = doc.outputBinaries
  result.itemLater = doc.outputBinaryLater
  result.restLater = doc.outputBinariesLater
  result.chosen = doc.outputBinary
  result.has = doc.hasOutputBinaries

proc writePatternHold(doc: var ProjectDoc; hold: CatalogHold[OutputPattern]) =
  doc.outputPatterns = hold.items
  doc.outputPatternLater = hold.itemLater
  doc.outputPatternsLater = hold.restLater
  doc.outputPattern = hold.chosen
  doc.hasOutputPatterns = hold.has

proc writeTextHold(doc: var ProjectDoc; hold: CatalogHold[OutputText]) =
  doc.outputTexts = hold.items
  doc.outputTextLater = hold.itemLater
  doc.outputTextsLater = hold.restLater
  doc.outputText = hold.chosen
  doc.hasOutputTexts = hold.has

proc writeBinaryHold(doc: var ProjectDoc; hold: CatalogHold[OutputBinary]) =
  doc.outputBinaries = hold.items
  doc.outputBinaryLater = hold.itemLater
  doc.outputBinariesLater = hold.restLater
  doc.outputBinary = hold.chosen
  doc.hasOutputBinaries = hold.has

proc catalogHold(doc: ProjectDoc; kind: typedesc[OutputPattern]): CatalogHold[OutputPattern] =
  patternHoldOf(doc)

proc catalogHold(doc: ProjectDoc; kind: typedesc[OutputText]): CatalogHold[OutputText] =
  textHoldOf(doc)

proc catalogHold(doc: ProjectDoc; kind: typedesc[OutputBinary]): CatalogHold[OutputBinary] =
  binaryHoldOf(doc)

proc writeCatalog(doc: var ProjectDoc; hold: CatalogHold[OutputPattern]) =
  writePatternHold(doc, hold)

proc writeCatalog(doc: var ProjectDoc; hold: CatalogHold[OutputText]) =
  writeTextHold(doc, hold)

proc writeCatalog(doc: var ProjectDoc; hold: CatalogHold[OutputBinary]) =
  writeBinaryHold(doc, hold)

proc applyCatalog[T](state: var AppState; origin: CommandOrigin;
    overlay: var Overlay[CatalogHold[T]];
    edit: proc(hold: var CatalogHold[T]): KeptFit): EditKept =
  ## The edit on the catalog in effect, and again on the document when
  ## `stores`. The document is never a copy of the overlay. An entry that is
  ## only in effect is left unwritten.
  let storing = stores(origin, knKeep, state.agentLevel)
  if not storing and not overlay.on:
    overlay = Overlay[CatalogHold[T]](on: true, value: catalogHold(state.project.doc, T))
  if overlay.on:
    var kept = catalogHold(state.project.doc, T)
    result = state.applyEdit(origin, knKeep, overlay.value, kept, true, edit)
    if result.stored: writeCatalog(state.project.doc, kept)
    if storing and not result.agentEntry and overlay.value == kept: overlay.on = false
  else:
    var kept = catalogHold(state.project.doc, T)
    result = state.applyEdit(origin, knKeep, kept, kept, false, edit)
    if result.stored: writeCatalog(state.project.doc, kept)
  if result.fit == kfSame: state.notKept = false
  elif result.stored and state.project.dir.len > 0 and not state.project.readOnly:
    state.projectChanged()

proc noteCatalog(state: var AppState; origin: CommandOrigin; what: string; outcome: EditKept) =
  if outcome.fit == kfSame: return
  if outcome.agentEntry:
    state.log.add(sevInfo, "commands", AgentEntryWords & ".")
  elif origin != coWindow and not stores(origin, knKeep, state.agentLevel):
    state.log.add(sevInfo, "commands", "The " & what & " is for this run only.")

proc livePatterns(state: AppState): CatalogHold[OutputPattern] =
  if state.patternOverlay.on: state.patternOverlay.value
  else: patternHoldOf(state.project.doc)

proc liveTexts(state: AppState): CatalogHold[OutputText] =
  if state.textOverlay.on: state.textOverlay.value
  else: textHoldOf(state.project.doc)

proc liveBinaries(state: AppState): CatalogHold[OutputBinary] =
  if state.binaryOverlay.on: state.binaryOverlay.value
  else: binaryHoldOf(state.project.doc)

proc namePattern(state: var AppState; cmd: Command) =
  ## Save, delete or choose a file-name pattern. At keep it is written; at
  ## change it is in effect for this run only. What cannot be done is said,
  ## and the project is not marked changed.
  if not state.inProject:
    state.log.add(sevWarning, "commands", NeedProjectPatterns)
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "commands", ReadOnlyPatterns)
    return
  if state.refuseLook(cmd): return
  template say(sentence: string) =
    state.log.add(sevWarning, "commands", sentence)
  let live = state.livePatterns
  case cmd.patternAction
  of npaSave:
    var p = cmd.namePattern
    p.name = strip(p.name)
    let why = patternProblem(p)
    if why.len > 0:
      say(why)
      return
    let inLive = findPattern(live.items, p.name) >= 0
    if not inLive and live.items.len >= MaxOutputPatterns:
      say(namePatternCap())
      return
    let outcome = state.applyCatalog(cmd.origin, state.patternOverlay,
      proc(hold: var CatalogHold[OutputPattern]): KeptFit =
      let i = findPattern(hold.items, p.name)
      if inLive and i < 0: return kfAbsent
      if i >= 0:
        let was = hold.items[i].name
        hold.items[i] = p
        if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = p.name
      else:
        hold.items.add p
        hold.itemLater.setLen(hold.items.len)
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "name pattern", outcome)
  of npaDelete:
    let label = strip(cmd.namePattern.name)
    if label.len == 0:
      say(patternProblem(cmd.namePattern))
      return
    let inLive = findPattern(live.items, label) >= 0
    if not inLive:
      say(noNamePattern(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.patternOverlay,
      proc(hold: var CatalogHold[OutputPattern]): KeptFit =
      let i = findPattern(hold.items, label)
      if i < 0: return kfAbsent
      let was = hold.items[i].name
      hold.items.delete(i)
      if i < hold.itemLater.len: hold.itemLater.delete(i)
      if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = ""
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "name pattern", outcome)
  of npaChoose:
    let label = strip(cmd.namePattern.name)
    if label.len == 0:
      if live.chosen.len == 0: return
      let outcome = state.applyCatalog(cmd.origin, state.patternOverlay,
        proc(hold: var CatalogHold[OutputPattern]): KeptFit =
        if hold.chosen.len == 0: return kfSame
        hold.chosen = ""
        kfApplied)
      state.noteCatalog(cmd.origin, "name pattern", outcome)
      return
    let inLive = findPattern(live.items, label) >= 0
    if not inLive:
      say(noNamePattern(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.patternOverlay,
      proc(hold: var CatalogHold[OutputPattern]): KeptFit =
      let i = findPattern(hold.items, label)
      if i < 0: return kfAbsent
      let stored = hold.items[i].name
      if hold.chosen == stored: return kfSame
      hold.chosen = stored
      kfApplied)
    state.noteCatalog(cmd.origin, "name pattern", outcome)

const
  NeedProjectTexts* = "Open or make a project to keep text header templates."
    ## said when an output text is saved, deleted or chosen with no project open

func outputTextCap*(): string =
  ## Why one more text header template cannot be kept.
  "at most " & $MaxOutputTexts & " text header templates are kept; delete one first"

func noOutputText*(name: string): string =
  ## Why a name that names no template cannot be deleted or chosen.
  "no text header template is named \"" & name & "\""

func findText(texts: openArray[OutputText]; name: string): int =
  # The template whose name matches `name`, spaces stripped, case ignored.
  # -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, t in texts:
    if cmpRunesIgnoreCase(t.name, want) == 0: return i
  -1

proc outputText(state: var AppState; cmd: Command) =
  ## Save, delete or choose a text header template, as `namePattern` does.
  ## At change it is in effect for this run only.
  if not state.inProject:
    state.log.add(sevWarning, "commands", NeedProjectTexts)
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "commands", ReadOnlyPatterns)
    return
  if state.refuseLook(cmd): return
  template say(sentence: string) =
    state.log.add(sevWarning, "commands", sentence)
  let live = state.liveTexts
  case cmd.textAction
  of otaSave:
    var t = cmd.textTemplate
    t.name = strip(t.name)
    let why = textProblem(t)
    if why.len > 0:
      say(why)
      return
    let inLive = findText(live.items, t.name) >= 0
    if not inLive and live.items.len >= MaxOutputTexts:
      say(outputTextCap())
      return
    let outcome = state.applyCatalog(cmd.origin, state.textOverlay,
      proc(hold: var CatalogHold[OutputText]): KeptFit =
      let i = findText(hold.items, t.name)
      if inLive and i < 0: return kfAbsent
      if i >= 0:
        let was = hold.items[i].name
        hold.items[i] = t
        if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = t.name
      else:
        hold.items.add t
        hold.itemLater.setLen(hold.items.len)
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "text header template", outcome)
  of otaDelete:
    let label = strip(cmd.textTemplate.name)
    if label.len == 0:
      say(textProblem(cmd.textTemplate))
      return
    if findText(live.items, label) < 0:
      say(noOutputText(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.textOverlay,
      proc(hold: var CatalogHold[OutputText]): KeptFit =
      let i = findText(hold.items, label)
      if i < 0: return kfAbsent
      let was = hold.items[i].name
      hold.items.delete(i)
      if i < hold.itemLater.len: hold.itemLater.delete(i)
      if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = ""
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "text header template", outcome)
  of otaChoose:
    let label = strip(cmd.textTemplate.name)
    if label.len == 0:
      if live.chosen.len == 0: return
      let outcome = state.applyCatalog(cmd.origin, state.textOverlay,
        proc(hold: var CatalogHold[OutputText]): KeptFit =
        if hold.chosen.len == 0: return kfSame
        hold.chosen = ""
        kfApplied)
      state.noteCatalog(cmd.origin, "text header template", outcome)
      return
    if findText(live.items, label) < 0:
      say(noOutputText(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.textOverlay,
      proc(hold: var CatalogHold[OutputText]): KeptFit =
      let i = findText(hold.items, label)
      if i < 0: return kfAbsent
      let stored = hold.items[i].name
      if hold.chosen == stored: return kfSame
      hold.chosen = stored
      kfApplied)
    state.noteCatalog(cmd.origin, "text header template", outcome)

const
  NeedProjectAuxMarks* = "Open or make a project to keep auxiliary marks in it."
    ## said when a project's auxiliary mark is set with no project open

proc askCorrelateAgain(state: var AppState; path: string) =
  ## A mark in force for the file at `path` changed: the correlated view of it on show, or
  ## the one being made, if any, is asked for again, as a change of the reference is.
  let oi = state.originIndex(path)
  if oi >= 0 and state.correlateOn and (state.derivedShown(state.sessions[oi].diskPath) or
      (not state.correlate.isNil and state.correlate.origin == state.sessions[oi].diskPath)):
    state.startCorrelate(oi, keepView = true)

func auxMarkWords(position: int; state: AuxMarkState; ms: float64): string =
  let what = "Auxiliary trace " & $position
  case state
  of amMarked:
    let text = if ms == trunc(ms) and abs(ms) < 1e15: $int64(ms) else: formatFloat(ms, ffDecimal, 3)
    what & " is marked for correlation, shifted by " & text & " ms"
  of amNotMarked: what & " is marked not for correlation"
  of amForget: what & " has no mark"

proc fileAuxMark(state: var AppState; cmd: Command) =
  ## `ckFileAuxMark`: the mark of an auxiliary position of an open file, a step of the file's
  ## edits (undo takes it back), kept with them when `keeps(cmd.origin)`.
  let path = canonical(cmd.auxFile)
  let oi = state.originIndex(path)
  if oi < 0:
    state.ignore(cmd, path & " is not open")
    return
  if not auxPositionStorable(cmd.auxPosition):
    state.ignore(cmd, "the auxiliary trace position is from 1 to " & $MaxAuxPosition)
    return
  if cmd.auxMarked == amMarked and not shiftStorable(cmd.auxShiftMs):
    state.ignore(cmd, shiftRefusal(cmd.auxShiftMs))
    return
  let s = state.sessions[oi]
  if state.refusesEdits(cmd, s.diskPath): return
  let keep = keeps(cmd.origin)
  template e: untyped = state.edits.mgetOrPut(state.keyOf(s.path), FileEdits())
  if e.setAuxMark(cmd.auxPosition, cmd.auxMarked, cmd.auxShiftMs, keep) > 0:
    let changed = e.nextUndo
    state.log.add(sevInfo, s.name, auxMarkWords(cmd.auxPosition, cmd.auxMarked,
      cmd.auxShiftMs) & (if keep: "." else:
      " (For this session only: an agent's change is not remembered with the file.)"))
    state.editsChanged(s.diskPath, changed)

proc projectAuxMark(state: var AppState; cmd: Command) =
  ## `ckProjectAuxMark`: the mark of an auxiliary position for every file of the project open,
  ## kept in the project document as a project's list is; what cannot be done is said.
  if not state.inProject:
    state.log.add(sevWarning, "commands", NeedProjectAuxMarks)
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "commands", ReadOnlyPatterns)
    return
  if not auxPositionStorable(cmd.auxPosition):
    state.ignore(cmd, "the auxiliary trace position is from 1 to " & $MaxAuxPosition)
    return
  if cmd.auxMarked == amNotMarked:
    state.ignore(cmd, "a project's mark is \"yes\" or \"forget\"; a file's \"no\" overrides it")
    return
  if cmd.auxMarked == amMarked and not shiftStorable(cmd.auxShiftMs):
    state.ignore(cmd, shiftRefusal(cmd.auxShiftMs))
    return
  if state.refuseLook(cmd): return
  let live = state.projectAuxMarks
  var inLive = false
  for m in live:
    if m.position == cmd.auxPosition: inLive = true
  let outcome = state.editOverlay(cmd.origin, knKeep, state.auxOverlay,
    state.project.doc.auxMarks, proc(marks: var seq[AuxMarkEntry]): KeptFit =
    var at = -1
    for i, m in marks:
      if m.position == cmd.auxPosition: at = i
    if inLive and at < 0: return kfAbsent
    let want = AuxMarkEntry(position: cmd.auxPosition, marked: true, ms: cmd.auxShiftMs)
    if cmd.auxMarked == amMarked:
      if at < 0:
        marks.add want
        marks.sort(proc (a, b: AuxMarkEntry): int = cmp(a.position, b.position))
        return kfApplied
      elif marks[at] != want:
        marks[at] = want
        return kfApplied
      else: return kfSame
    elif at >= 0:
      marks.delete(at)
      return kfApplied
    kfSame)
  if outcome.fit == kfSame:
    state.notKept = false
    return
  if outcome.stored and not state.project.readOnly: state.projectChanged()
  let where =
    if outcome.agentEntry: AgentEntryWords
    elif not stores(cmd.origin, knKeep, state.agentLevel): "for this run only"
    else: "in every file of the project"
  state.log.add(sevInfo, "project", auxMarkWords(cmd.auxPosition, cmd.auxMarked,
    cmd.auxShiftMs) & " " & where & ".")
  for s in state.sessions:
    if not s.derived: state.askCorrelateAgain(s.diskPath)

func stationMoveUnit*(state: AppState): SurveyUnit =
  ## The unit the station moves are written in: the project's survey's when it is a length;
  ## not given otherwise.
  state.surveyLengthUnit

func moveDistanceWords*(state: AppState; d: float64): string =
  ## A distance `d` in survey units, in metres when the unit is a length ("41.8 m"), else
  ## in the survey's own units.
  let m = state.stationMoveUnit.metresPerUnit
  if m == m: formatFloat(d * m, ffDecimal, 1) & " m"
  else: formatFloat(d, ffDecimal, 1) & " units"

func headerMoveOffered*(state: AppState; d: float64): bool =
  ## Whether a header position `d` survey units from the one in force is offered as a station
  ## move: any move above zero, of any size. A position equal to the one in force has nothing
  ## to record.
  let m = state.stationMoveUnit.metresPerUnit
  d == d and d * (if m == m: m else: 1.0) > 0

func stationWords*(k: StationKey): string =
  ## "12/1007", or "12/1007 index 2" for a station with an index above 1.
  func num(x: float64): string =
    if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 2)
  num(k.line) & "/" & num(k.point) & (if k.index > 1: " index " & $k.index else: "")

proc traceRuleWords*(state: AppState; id: int): seq[string] =
  ## What the project's trace rules hold for survey-wide trace `id`, one sentence for each
  ## (killed, polarity reversed, excluded from the plot's filters, filtered by its own
  ## filter), each "... from <UTC time> on by a project rule"; none when no rule holds, the
  ## file is not open or the trace is auxiliary. For the status bar and the Headers window,
  ## beside what the file's own edits say.
  let i = state.findTrace(id)
  if i < 0 or state.traceRules.len == 0: return
  let s = state.sessions[i]
  let t = id - s.base
  if s.filePtr != nil and s.filePtr[].hasKeys and t in 0 ..< s.filePtr[].len and
      isSeismic(s.filePtr[].index, t):
    result = state.traceRules.ruleWords(s.filePtr[].index.keys[t], utcWords)

proc ownPositionState*(state: AppState; trace: int): tuple[kind: OwnPositionKind; why: string] =
  ## What is known of the receiver position the header of survey-wide trace `trace` gives,
  ## read from the file on disk by `ckOwnPosition`.
  result = (kind: opReading, why: "")
  let i = state.findTrace(trace)
  if i < 0: return
  let local = trace - state.sessions[i].base
  for o in state.ownPositions:
    if o.session == state.sessions[i].id and o.index == local:
      if o.why.len > 0: return (kind: opNotRead, why: o.why)
      let k = o.keys
      return (kind: if k.rcvX == k.rcvX and k.rcvY == k.rcvY and (k.rcvX != 0 or k.rcvY != 0):
        opGiven else: opNone, why: "")

proc ownPositionOf*(state: AppState; trace: int): Option[tuple[x, y, z: float64]] =
  ## The receiver position the header of survey-wide trace `trace` gives, read from the file
  ## on disk by `ckOwnPosition`; none until it is read, when the header gives none (NaN or
  ## (0, 0)) and when it was not read (`ownPositionState`).
  result = none(tuple[x, y, z: float64])
  if state.ownPositionState(trace).kind != opGiven: return
  let i = state.findTrace(trace)
  let local = trace - state.sessions[i].base
  for o in state.ownPositions:
    if o.session == state.sessions[i].id and o.index == local:
      return some((x: o.keys.rcvX, y: o.keys.rcvY, z: o.keys.rcvZ))

func keysInMemory*(state: AppState; trace: int): Option[TraceKeys] =
  ## The keys the index holds of survey-wide trace `trace`, as a survey join or a station
  ## move left them; none when no open file has it or the file has no keys. Reads no file.
  result = none(TraceKeys)
  let i = state.findTrace(trace)
  if i < 0: return
  let local = trace - state.sessions[i].base
  template keys: untyped = state.sessions[i].filePtr[].index.keys
  if local in 0 ..< keys.len: result = some(keys[local])

proc keysHeld*(state: AppState; trace: int): tuple[keys: Option[TraceKeys]; busy: bool] =
  ## `keysInMemory`, copied only while no job has the file to itself (a job replaces its keys);
  ## `busy` when one has, and then no keys.
  result = (keys: none(TraceKeys), busy: false)
  let i = state.findTrace(trace)
  if i < 0: return
  let path = state.sessions[i].path
  if not state.jobs.hold(path):
    result.busy = true
    return
  result.keys = state.keysInMemory(trace)
  discard state.jobs.release(path)

func ownPositionReads*(state: AppState): int {.inline.} =
  ## How many reads of a trace's own header position were started (`askOwnPosition`).
  state.ownReadCount

proc askOwnPosition(state: var AppState; cmd: Command) =
  ## `ckOwnPosition`: has a job read the position trace `ownTrace`'s own header gives, unless
  ## it is known (an answer of none too) or being read; a file in memory or a derived view has
  ## no header of its own to read.
  let i = state.findTrace(cmd.ownTrace)
  if i < 0: return
  let s = state.sessions[i]
  if s.derived or s.isSignature or s.noSeismic or s.file.inMemory: return
  let local = cmd.ownTrace - s.base
  for o in state.ownPositions:
    if o.session == s.id and o.index == local: return
  for o in state.ownAsking:
    if o.session == s.id and o.index == local: return
  state.ownAsking.add (session: s.id, index: local)
  inc state.ownReadCount
  discard state.jobs.submit(JobSpec(title: "Read the header position of a trace of " & s.name,
    lane: jlInteractive, reads: @[s.path]), ownPositionWork(s.filePtr, s.path, s.id, local,
    s.facts.opened.choice, indexCacheFile(state.indexCache, s.path), state.inbox.poster,
        state.ownReadLimit))

func headerUnitsProblem*(state: AppState; trace: int): string =
  ## Why the position the header of survey-wide trace `trace` gives cannot be taken as a
  ## station move: the file's positions are in another length unit than the survey's. "" when
  ## they agree, are not both known, or no join was made.
  let i = state.findTrace(trace)
  if i < 0: return ""
  let j = state.joinedOf(state.sessions[i].id)
  if j < 0: return ""
  let (file, survey) = (state.joins[j].units.file, state.joins[j].units.survey)
  if file.lengthUnitKnown and survey.lengthUnitKnown and file != survey:
    "the file's positions are in " & $file & " and the survey's in " & $survey &
      ": type the position instead"
  else: ""

func movesAppliedTo*(state: AppState; key: StationKey): seq[StationMove] =
  ## The moves that position receiver station `key`: those of the first station the join
  ## would find for it (its own index, else an "any index" move, else for index 0 index 1),
  ## as `movedPosition` takes them; not a move that serves another index.
  for indexTry in stationIndexTries(key.index):
    let at = stationKey(key.line, key.point, indexTry)
    for m in state.stationMoves:
      if m.station == at: result.add m
    if result.len > 0: return

const
  KeptTimeWords = "a time is UTC seconds from 1970, no further from it than " &
    $int64(MaxKeptTime) & " (the year 5138)"
  MaxStationNumber = 1e8 ## a line or point a move may name (SPS: F10.2)
  MaxMovePosition = 1e9  ## the largest x, y or elevation of a move, in the survey's units

proc setSensors*(state: var AppState; table: SensorTable; origin = coWindow) =
  ## Replaces the sensors in effect. A window writes the document. An agent below
  ## keep holds the table for this run only. Reads no file.
  assertUiThread()
  if origin != coWindow and state.agentLevel < alChange: return
  if not stores(origin, knKeep, state.agentLevel):
    if not state.sensorOverlay.on:
      state.sensorOverlay = Overlay[SensorTable](on: true, value: state.project.doc.sensors)
    state.sensorOverlay.on = true
    state.sensorOverlay.value = table
    state.notKept = true
    inc state.project.revision
    return
  state.project.doc.sensors = table
  if state.sensorOverlay.on:
    state.sensorOverlay.value = table
    state.sensorOverlay.on = false
  inc state.project.revision
  if state.project.dir.len > 0 and not state.project.readOnly: state.projectChanged()
  elif state.project.dir.len > 0:
    state.log.add(sevWarning, "project", "The project is read-only: the sensors are for " &
      "this run only.")

func sensorUnitOf(word: string): Option[SensitivityUnit] =
  ## The unit a command names, by its symbol (`$unit`), or the plain-text form of one.
  let w = word.strip.replace("u", "µ")
  for u in OfferedUnits:
    if $u == w or $u == w.replace("2", "²"): return some(u)

proc sensorCommand(state: var AppState; cmd: Command) =
  ## `ckSensor`: the sensitivity of one component's sensor is typed, or its row taken away.
  ## Kept in the project, or for this run when none is open or it is read-only, and said so.
  if cmd.sensorComponent notin 1 .. 255:
    state.ignore(cmd, "a component is a number from 1 to 255")
    return
  if state.refuseLook(cmd): return
  let component = uint8(cmd.sensorComponent)
  var table = state.sensors
  let inLive = table.find(component) >= 0
  if cmd.sensorForget:
    if not inLive:
      state.ignore(cmd, "no sensor of " & componentName(component) & " is kept")
      return
  else:
    let unit = sensorUnitOf(cmd.sensorUnit)
    if unit.isNone:
      state.ignore(cmd, "a sensitivity's unit is one of " & OfferedUnits.mapIt($it).join(", "))
      return
    let old = table.get(component)
    var row = SensorRow(component: component, value: cmd.sensorValue, unit: unit.get)
    if old.isSome: row.later = old.get.later
    if not row.sensorOk:
      state.ignore(cmd, "a sensitivity is a finite number above 0 whose value in SI is " &
        "between " & $MinSensitivity & " and " & $MaxSensitivity & " volts per unit")
      return
    if not inLive and not table.put(row):
      state.ignore(cmd, "at most " & $MaxSensors & " sensors are kept")
      return
  let outcome = state.editOverlay(cmd.origin, knKeep, state.sensorOverlay,
    state.project.doc.sensors, proc(held: var SensorTable): KeptFit =
    if cmd.sensorForget:
      if inLive and held.find(component) < 0: return kfAbsent
      if not held.remove(component): return kfSame
      return kfApplied
    let unit = sensorUnitOf(cmd.sensorUnit)
    let old = held.get(component)
    if inLive and old.isNone: return kfAbsent
    var row = SensorRow(component: component, value: cmd.sensorValue, unit: unit.get)
    if old.isSome: row.later = old.get.later
    if old.isSome and old.get.value == row.value and old.get.unit == row.unit: return kfSame
    if not held.put(row): return kfAbsent
    kfApplied)
  if outcome.fit == kfSame:
    state.notKept = false
    return
  if outcome.fit == kfApplied: inc state.project.revision
  if outcome.stored and state.project.dir.len > 0 and not state.project.readOnly:
    state.projectChanged()
  elif outcome.stored and state.project.dir.len > 0:
    state.log.add(sevWarning, "project", "The project is read-only: the sensors are for " &
      "this run only.")
  let keptIn =
    if outcome.agentEntry: AgentEntryWords
    elif not stores(cmd.origin, knKeep, state.agentLevel): "for this run only"
    elif not state.inProject: "for this run only (no project is open)"
    elif state.project.readOnly: "for this run only (the project is read-only)"
    else: "in the project"
  if cmd.sensorForget:
    state.log.add(sevInfo, "project", "The sensor of " & componentName(component) &
      " is removed " & keptIn & ".")
  else:
    let unit = sensorUnitOf(cmd.sensorUnit).get
    let old = table.get(component)
    state.log.add(sevInfo, "project", "The sensor of " & componentName(component) & " is " &
      significant(cmd.sensorValue, 6) & " " & $unit & ", " & keptIn & ", as wired (a shunt " &
      "lowers a data sheet's open-circuit figure); only the flat band is converted." &
      (if old.isSome: " It replaces " & significant(old.get.value, 6) & " " & $old.get.unit &
        "." else: ""))

proc restoreKept(state: var AppState; step: KeptStep; back: bool) =
  case step.kind
  of kuMoves:
    let live = if back: step.moveLive0 else: step.moveLive1
    let kept = if back: step.moveKept0 else: step.moveKept1
    let on = if back: step.moveOn0 else: step.moveOn1
    let docWas = state.project.doc.stationMoves
    state.moveOverlay = Overlay[StationMoves](on: on, value: live)
    state.project.doc.stationMoves = kept
    state.followMoves(kept != docWas)
  of kuRules:
    let live = if back: step.ruleLive0 else: step.ruleLive1
    let kept = if back: step.ruleKept0 else: step.ruleKept1
    let on = if back: step.ruleOn0 else: step.ruleOn1
    let docWas = state.project.doc.traceRules
    state.ruleOverlay = Overlay[TraceRules](on: on, value: live)
    state.project.doc.traceRules = kept
    state.followRules(kept != docWas)
  of kuRoles:
    let live = if back: step.roleLive0 else: step.roleLive1
    let kept = if back: step.roleKept0 else: step.roleKept1
    state.vibLayouts = live
    if step.roleInProject:
      if step.touchedKept:
        let was = state.project.doc.vibRoles
        state.project.doc.vibRoles = kept
        if was != kept and state.project.dir.len > 0 and not state.project.readOnly:
          state.projectChanged()
    else:
      var shown = state.settings
      shown.vibRoles = live
      state.takeSettings(shown)
      if step.touchedKept:
        var saved = state.kept
        saved.vibRoles = kept
        state.keepSettings(saved)

proc undoKeptEdit*(state: var AppState): bool =
  ## Undoes the last window edit of the station moves, the trace rules or the
  ## plot roles, in what is in effect and in what a save writes. An entry an
  ## agent added for this run, which that edit changed only in what is in
  ## effect, is put back there and is not written: a save never held it.
  if state.keptUndo.len == 0: return false
  let step = state.keptUndo.pop
  state.keptRedo.add step
  state.restoreKept(step, back = true)
  if step.agentEntry:
    state.log.add(sevInfo, "project", "Undone in what is in effect only: the entry is the " &
      "agent's for this session, and a save does not write it.")
  else:
    state.log.add(sevInfo, "project", "Undone in what is in effect and in what a save writes.")
  true

proc redoKeptEdit*(state: var AppState): bool =
  ## Applies again the window edit `undoKeptEdit` put back, in both copies.
  ## An agent's overlay entry that the undone edit did not write stays unwritten.
  if state.keptRedo.len == 0: return false
  let step = state.keptRedo.pop
  state.keptUndo.add step
  state.restoreKept(step, back = false)
  if step.agentEntry:
    state.log.add(sevInfo, "project", "Done again in what is in effect only: the entry is the " &
      "agent's for this session, and a save does not write it.")
  else:
    state.log.add(sevInfo, "project", "Done again in what is in effect and in what a save writes.")
  true

func keptWhere(state: AppState; origin: CommandOrigin; outcome: EditKept): string =
  if outcome.agentEntry: AgentEntryWords
  elif not stores(origin, knKeep, state.agentLevel): "for this run only"
  elif not state.inProject: "for this run only (no project is open)"
  elif state.project.readOnly: "for this run only (the project is read-only)"
  else: "in the project"

proc stationMove(state: var AppState; cmd: Command) =
  ## `ckStationMove`: a receiver station sits at another position (from a time on), or its
  ## move is taken away. Kept in the project, or for this run when none is open or it is
  ## read-only, and said so; the open files take it at once (`setStationMoves`).
  func finite(x: float64): bool = x == x and abs(x) < Inf
  if not (finite(cmd.moveLine) and finite(cmd.movePoint)) or cmd.moveIndex notin 0 .. 32767:
    state.ignore(cmd, "a receiver station is a line, a point and an index from 0")
    return
  if abs(cmd.moveLine) >= MaxStationNumber or abs(cmd.movePoint) >= MaxStationNumber:
    state.ignore(cmd, "a line or point is below " & $int64(MaxStationNumber) &
      " (a survey file's number has eight digits and two decimals)")
    return
  if cmd.moveHasFrom and not finite(cmd.moveFrom):
    state.ignore(cmd, "the time a move holds from is not a number")
    return
  if cmd.moveHasFrom and not keptTime(cmd.moveFrom):
    state.ignore(cmd, KeptTimeWords)
    return
  if not cmd.moveForget:
    if not (finite(cmd.moveX) and finite(cmd.moveY) and
        (not cmd.moveHasElev or finite(cmd.moveElev))):
      state.ignore(cmd, "the position of a station is a number for x and y, and for the " &
        "elevation when given")
      return
    if abs(cmd.moveX) > MaxMovePosition or abs(cmd.moveY) > MaxMovePosition or
        (cmd.moveHasElev and abs(cmd.moveElev) > MaxMovePosition):
      state.ignore(cmd, "a position is within " & $int64(MaxMovePosition) & " units of the origin")
      return
  let key = stationKey(cmd.moveLine, cmd.movePoint, int16(cmd.moveIndex))
  let whenFrom = if cmd.moveHasFrom: some(cmd.moveFrom) else: none(float64)
  func holds(moves: StationMoves): bool =
    for m in moves:
      if m.station == key and m.fromTime == whenFrom: return true
  let present = holds(state.stationMoves)
  let station = "receiver " & stationWords(key)
  let fromWords = if cmd.moveHasFrom: " from " & utcWords(cmd.moveFrom) & " on" else: ""
  let forgetting = cmd.moveForget
  if forgetting and not present:
    state.ignore(cmd, "no move of " & station & fromWords & " is kept")
    return
  if not forgetting and not state.stationMoves.fits(key, whenFrom):
    state.ignore(cmd, "at most " & $MaxStationMoves & " station moves are kept")
    return
  let move = StationMove(station: key, fromTime: whenFrom, x: cmd.moveX, y: cmd.moveY,
    elev: (if cmd.moveHasElev: some(cmd.moveElev) else: none(float64)),
    note: cleanNote(cmd.moveNote))
  if not forgetting:
    var trial = state.stationMoves
    trial.add move
    if state.project.doc.breaksDocument(trial, state.traceRules):
      state.ignore(cmd, "The project is too large to hold more station moves: remove some first.")
      return
    if not present and stores(cmd.origin, knKeep, state.agentLevel):
      if not state.project.doc.stationMoves.fits(key, whenFrom):
        state.ignore(cmd, "at most " & $MaxStationMoves & " station moves are kept")
        return
      var trialKept = state.project.doc.stationMoves
      trialKept.add move
      if state.project.doc.breaksDocument(trialKept, state.traceRules):
        state.ignore(cmd, "The project is too large to hold more station moves: remove some first.")
        return
  let dated = not forgetting and not cmd.moveHasFrom and
    state.stationMoves.anyIt(it.station == key and it.fromTime.isSome)
  let outcome = state.applyMoveEdit(cmd.origin, proc(value: var StationMoves): KeptFit =
    if forgetting or present:
      if not holds(value): return kfAbsent
      if forgetting: discard value.remove(key, whenFrom)
      else: value.add move
      return kfApplied
    value.add move
    kfApplied)
  let keptIn = state.keptWhere(cmd.origin, outcome)
  if cmd.moveForget:
    state.log.add(sevInfo, "project", "The move of " & station & fromWords & " is removed " &
      keptIn & ": its position comes from the survey or the headers again.")
  else:
    let target = "(" & formatFloat(cmd.moveX, ffDecimal, 2) & ", " &
      formatFloat(cmd.moveY, ffDecimal, 2) & ")"
    let how =
      if cmd.moveHasWas:
        let d = hypot(cmd.moveX - cmd.moveWasX, cmd.moveY - cmd.moveWasY)
        " is moved " & state.moveDistanceWords(d) & ": (" &
          formatFloat(cmd.moveWasX, ffDecimal, 2) & ", " &
          formatFloat(cmd.moveWasY, ffDecimal, 2) & ") → " & target
      else: " is moved to " & target
    state.log.add(sevInfo, "project", station.capitalizeAscii & how & fromWords & ", " &
      keptIn & "." & (if dated: " A move of this station from a time on is kept: the traces " &
      "from that time on keep its position." else: ""))

proc traceRuleCommand(state: var AppState; cmd: Command) =
  ## `ckTraceRule`: a receiver's component is reversed, killed, excluded from the plot's
  ## filters or filtered from a time on, or such an entry is taken away. Kept in the project,
  ## or for this run when none is open or it is read-only, and said so (as a station move
  ## is); the panels read their records again at once (`setTraceRules`).
  func finite(x: float64): bool = x == x and abs(x) < Inf
  if not (finite(cmd.ruleLine) and finite(cmd.rulePoint)) or cmd.ruleIndex notin 0 .. 32767:
    state.ignore(cmd, "a receiver station is a line, a point and an index from 0")
    return
  if abs(cmd.ruleLine) >= MaxStationNumber or abs(cmd.rulePoint) >= MaxStationNumber:
    state.ignore(cmd, "a line or point is below " & $int64(MaxStationNumber) &
      " (a survey file's number has eight digits and two decimals)")
    return
  if cmd.ruleComponent notin 0 .. 255:
    state.ignore(cmd, "a component is a number from 0 to 255")
    return
  if not cmd.ruleAlways:
    if not finite(cmd.ruleFrom):
      state.ignore(cmd, "the time a rule holds from is not a number")
      return
    if not keptTime(cmd.ruleFrom):
      state.ignore(cmd, KeptTimeWords)
      return
  let key = stationKey(cmd.ruleLine, cmd.rulePoint, int16(cmd.ruleIndex))
  let who = "component " & $cmd.ruleComponent & " of receiver " & stationWords(key)
  let fromWords =
    if cmd.ruleAlways: " in all records"
    else: " from " & utcWords(cmd.ruleFrom) & " on"
  let forgetting = cmd.ruleForget
  let component = cmd.ruleComponent
  let kind = cmd.ruleKind
  let always = cmd.ruleAlways
  let fromTime = cmd.ruleFrom
  func holds(rules: TraceRules): bool =
    for r in rules:
      if r.station == key and r.component == component and r.kind == kind and
          r.always == always and (always or r.fromTime == fromTime): return true
  let present = holds(state.traceRules)
  if forgetting and not present:
    state.ignore(cmd, "no " & $kind & " rule of " & who & fromWords & " is kept")
    return
  let rule = TraceRule(station: key, component: component, kind: kind,
    filter: OwnFilter(spec: cmd.ruleProcessing, place: cmd.rulePlace), on: cmd.ruleOn,
    always: always, fromTime: if always: 0.0 else: fromTime)
  if not forgetting:
    var trial = state.traceRules
    if not trial.put(rule):
      state.ignore(cmd, "at most " & $MaxTraceRules & " trace rules are kept, " &
        $MaxFilterRules & " of them with a filter")
      return
    if state.project.doc.breaksDocument(state.stationMoves, trial):
      state.ignore(cmd, "The project is too large to hold more trace rules: remove some first.")
      return
    if not present and stores(cmd.origin, knKeep, state.agentLevel):
      var trialKept = state.project.doc.traceRules
      if not trialKept.put(rule):
        state.ignore(cmd, "at most " & $MaxTraceRules & " trace rules are kept, " &
          $MaxFilterRules & " of them with a filter")
        return
      if state.project.doc.breaksDocument(state.project.doc.stationMoves, trialKept):
        state.ignore(cmd, "The project is too large to hold more trace rules: remove some first.")
        return
  let outcome = state.applyRuleEdit(cmd.origin, proc(value: var TraceRules): KeptFit =
    if forgetting or present:
      if not holds(value): return kfAbsent
      if forgetting:
        discard value.forget(key, component, kind, fromTime, always)
      elif not value.put(rule):
        return kfAbsent
      return kfApplied
    if not value.put(rule): return kfAbsent
    kfApplied)
  let keptIn = state.keptWhere(cmd.origin, outcome)
  if cmd.ruleForget:
    state.log.add(sevInfo, "project", "The " & $cmd.ruleKind & " rule of " & who & fromWords &
      " is removed " & keptIn & ".")
  else:
    state.log.add(sevInfo, "project", who.capitalizeAscii & (if cmd.ruleOn: " is " else:
      " is no longer ") & (case cmd.ruleKind
      of rkReversed: "polarity reversed"
      of rkKilled: "killed"
      of rkExcluded: "excluded from the plot's filters"
      of rkFilter: "filtered by its own filter") & fromWords & ", " & keptIn & ".")

const
  NeedProjectBinaries* = "Open or make a project to keep binary header sets."
    ## said when a binary header set is saved, deleted or chosen with no project open

func outputBinaryCap*(): string =
  ## Why one more binary header set cannot be kept.
  "at most " & $MaxOutputBinaries & " binary header sets are kept; delete one first"

func noOutputBinary*(name: string): string =
  ## Why a name that names no set cannot be deleted or chosen.
  "no binary header set is named \"" & name & "\""

func findBinary(sets: openArray[OutputBinary]; name: string): int =
  # The set whose name matches `name`, spaces stripped, case ignored.
  # -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, b in sets:
    if cmpRunesIgnoreCase(b.name, want) == 0: return i
  -1

proc outputBinary(state: var AppState; cmd: Command) =
  ## Save, delete or choose a binary header set, as `outputText` does.
  ## At change it is in effect for this run only.
  if not state.inProject:
    state.log.add(sevWarning, "commands", NeedProjectBinaries)
    return
  if state.project.readOnly:
    state.log.add(sevWarning, "commands", ReadOnlyPatterns)
    return
  if state.refuseLook(cmd): return
  template say(sentence: string) =
    state.log.add(sevWarning, "commands", sentence)
  let live = state.liveBinaries
  case cmd.binaryAction
  of obaSave:
    var b = cmd.binarySet
    b.name = strip(b.name)
    let why = binaryProblem(b)
    if why.len > 0:
      say(why)
      return
    let inLive = findBinary(live.items, b.name) >= 0
    if not inLive and live.items.len >= MaxOutputBinaries:
      say(outputBinaryCap())
      return
    let outcome = state.applyCatalog(cmd.origin, state.binaryOverlay,
      proc(hold: var CatalogHold[OutputBinary]): KeptFit =
      let i = findBinary(hold.items, b.name)
      if inLive and i < 0: return kfAbsent
      if i >= 0:
        let was = hold.items[i].name
        hold.items[i] = b
        if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = b.name
      else:
        hold.items.add b
        hold.itemLater.setLen(hold.items.len)
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "binary header set", outcome)
  of obaDelete:
    let label = strip(cmd.binarySet.name)
    if label.len == 0:
      say(binaryProblem(cmd.binarySet))
      return
    if findBinary(live.items, label) < 0:
      say(noOutputBinary(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.binaryOverlay,
      proc(hold: var CatalogHold[OutputBinary]): KeptFit =
      let i = findBinary(hold.items, label)
      if i < 0: return kfAbsent
      let was = hold.items[i].name
      hold.items.delete(i)
      if i < hold.itemLater.len: hold.itemLater.delete(i)
      if cmpRunesIgnoreCase(hold.chosen, was) == 0: hold.chosen = ""
      hold.has = true
      kfApplied)
    state.noteCatalog(cmd.origin, "binary header set", outcome)
  of obaChoose:
    let label = strip(cmd.binarySet.name)
    if label.len == 0:
      if live.chosen.len == 0: return
      let outcome = state.applyCatalog(cmd.origin, state.binaryOverlay,
        proc(hold: var CatalogHold[OutputBinary]): KeptFit =
        if hold.chosen.len == 0: return kfSame
        hold.chosen = ""
        kfApplied)
      state.noteCatalog(cmd.origin, "binary header set", outcome)
      return
    if findBinary(live.items, label) < 0:
      say(noOutputBinary(label))
      return
    let outcome = state.applyCatalog(cmd.origin, state.binaryOverlay,
      proc(hold: var CatalogHold[OutputBinary]): KeptFit =
      let i = findBinary(hold.items, label)
      if i < 0: return kfAbsent
      let stored = hold.items[i].name
      if hold.chosen == stored: return kfSame
      hold.chosen = stored
      kfApplied)
    state.noteCatalog(cmd.origin, "binary header set", outcome)

proc displayPreset(state: var AppState; cmd: Command) =
  ## A named display preset (`core/displaypresets`) applied to a panel, or
  ## saved, renamed or deleted: in the settings in effect, and in those kept
  ## when a window asks (`change`). What cannot be done is said, checked on
  ## the presets in effect. While a project is open the presets are its
  ## own: a window's change is kept in the project, not in the settings.
  let inProject = state.inProject
  let by = if inProject: coAgent else: cmd.origin # (in effect only: the project keeps them)
  defer:
    if inProject and keeps(cmd.origin) and not state.project.readOnly and
        state.settings.displayPresets != state.project.doc.displayPresets:
      state.project.doc.displayPresets = state.settings.displayPresets
      state.project.doc.hasPresets = true
      state.projectChanged()
  let k = state.findPanel(cmd.panel)
  var why = ""
  if cmd.presetAction in {paApply, paSave} and k < 0:
    state.ignore(cmd, $cmd.panel & " does not exist")
  elif cmd.presetAction in {paApply, paSave} and state.panels[k].layers.len == 0:
    state.ignore(cmd, $cmd.panel & " shows nothing")
  else:
    let (name, newName) = (cmd.presetName, cmd.presetNewName)
    case cmd.presetAction
    of paApply:
      let i = state.settings.displayPresets.find(name)
      if i < 0: state.ignore(cmd, "no display preset is named \"" & cleanName(name) & "\"")
      else:
        state.applyCommand Command(origin: cmd.origin, kind: ckDisplay, panel: cmd.panel,
          display: withPreset(state.panels[k].layers[0].display,
          state.settings.displayPresets[i].display))
    of paSave:
      let d = state.panels[k].layers[0].display
      discard saved(state.settings.displayPresets, name, d, why)
      if why.len > 0: state.ignore(cmd, why)
      else: state.change(by, s): s.displayPresets = saved(s.displayPresets, name, d, why)
    of paRename:
      discard renamed(state.settings.displayPresets, name, newName, why)
      if why.len > 0: state.ignore(cmd, why)
      else:
        state.change(by, s):
          s.displayPresets = renamed(s.displayPresets, name, newName, why)
    of paDelete:
      discard deleted(state.settings.displayPresets, name, why)
      if why.len > 0: state.ignore(cmd, why)
      else: state.change(by, s): s.displayPresets = deleted(s.displayPresets, name, why)

proc holdCursor(state: var AppState; cmd: Command) =
  ## `ckSpectrumCursor`: a spectrum window's cursor held at a bin's
  ## frequency and on a curve (within those its plot shows), or let go.
  let w = state.findSpectrum(cmd.spectrum)
  if w < 0:
    state.ignore(cmd, "there is no spectrum window " & $cmd.spectrum)
    return
  template sw: untyped = state.spectra[w]
  if cmd.cursor.held and sw.spectrum.raw.len == 0:
    state.ignore(cmd, sw.title & " has no spectrum to put its cursor on")
    return
  let was = (sw.cursor, sw.cursorHz, sw.cursorCurve)
  let moved = sw.holdAt(cmd.cursor) # a frequency and a curve, kept so by `followSpectrum`
  if cmd.origin == coAgent: # the keys never ask past the plot
    for words in moved: state.log.add(sevInfo, "spectrum", sw.title & "'s cursor: " & words)
  if (sw.cursor, sw.cursorHz, sw.cursorCurve) != was: inc sw.revision

proc stepTrace(state: var AppState; cmd: Command) =
  ## `ckStepTrace`: the next (or previous) trace of the record, in the
  ## order shown, selected alone, and the plot scrolled to keep it in view.
  ## From an FFT window of one trace: from its trace; else from the
  ## selection (the trace clicked last; else its last, or its first going
  ## back: `stepStart`), else the trace under the pointer, else the first in
  ## view. A frozen FFT window keeps its trace and steps the plot's
  ## selection (from its own trace while nothing is selected or under the
  ## pointer). One not frozen follows that selection, as every other change
  ## of the plot (`followSpectra`).
  if cmd.stepBy == 0:
    state.ignore(cmd, "a step of 0 traces")
    return
  let w = if cmd.spectrum != LiveSpectrum: state.findSpectrum(cmd.spectrum) else: 0
  if w < 0:
    state.ignore(cmd, "there is no FFT window " & $cmd.spectrum)
    return
  let panel = if w > 0: state.spectra[w].panel
              elif cmd.spectrumOf == NoPanel: MainPanel
              else: cmd.spectrumOf
  let k = state.findPanel(panel)
  let i = if k >= 0: state.shownFile(k) else: -1
  if i < 0 or not state.panels[k].laidOut or state.panels[k].shown.len == 0:
    state.ignore(cmd, "the plot shows no trace to step through")
    return
  template p: untyped = state.panels[k]
  let s = state.sessions[i]
  # A frozen FFT window keeps its trace: it steps the plot's selection (from
  # its own trace while nothing is selected or under the pointer).
  let frozen = w > 0 and state.spectra[w].frozen
  let own = if w > 0 and state.spectra[w].traces.len == 1 and state.spectra[w].traces[0] in s:
              p.shown.find(state.spectra[w].traces[0] - s.base)
            else: -1
  var start = if frozen: -1 else: own
  if start < 0: start = state.selection.stepStart(p.shown, s.base, cmd.stepBy)
  if start < 0: start = own
  let to = if start >= 0: start + cmd.stepBy
           else: visiblePositions(p.layout, p.view).a
  if to notin 0 ..< p.shown.len:
    state.ignore(cmd, "the record " & (if to < 0: "starts" else: "ends") & " there")
    return
  let trace = s.base + p.shown[to]
  state.selection.select([trace], smReplace)
  # The plot keeps it in view: scrolled by as little as it takes.
  var v = p.view
  let width = v.traces.hi - v.traces.lo
  if float64(to) - 0.5 < v.traces.lo: v.traces = Span(lo: float64(to) - 0.5,
    hi: float64(to) - 0.5 + width)
  elif float64(to) + 0.5 > v.traces.hi: v.traces = Span(lo: float64(to) + 0.5 - width,
    hi: float64(to) + 0.5)
  v = kept(v, p.viewLimits(v.columns))
  if v != p.view:
    p.view = v
    inc p.jumps # set by `core`: the frontend follows
    state.requestView(k)
    state.settleGain(k, cmd.origin)
  # A frozen FFT window keeps its trace; one not frozen follows the selection
  # `followSpectra` picks from this step.
  if frozen and cmd.origin == coAgent:
    state.log.add(sevInfo, "spectrum", state.spectra[w].title & " is frozen: it keeps its " &
      "trace (the plot's selection stepped to trace " & $(p.shown[to] + 1) & ")")

proc loadReferences(state: var AppState; folder: string; main: bool) =
  ## Reads the archive in `folder`, off this thread.
  if folder.len == 0: return
  discard state.jobs.submit(JobSpec(title: "Read the reference archive", lane: jlInteractive),
    listWork(folder, main, state.inbox.poster))

proc refsWritable(state: AppState): string =
  ## Why the archive in force cannot be written; "" when it can.
  if state.refsHome.len == 0: "there is no reference archive in this run"
  elif state.inProject and state.project.readOnly:
    "the project is open read-only (" & state.project.whyReadOnly & ")"
  else: ""

proc keepChoice(state: var AppState; origin: CommandOrigin; id: string) =
  ## The plots use reference `id` ("" : none). What a save writes changes
  ## only when `stores`: a change, so only a window's choice is kept. With no
  ## project, the settings in effect still change.
  state.commitKept(origin, knChange):
    state.chosenRef = id
    inc state.refsRev
    if not state.inProject:
      var live = state.settings
      live.referenceId = id
      state.takeSettings(live)
  do:
    if state.inProject:
      if not state.project.readOnly:
        state.project.doc.referenceId = id
        state.projectChanged()
      else:
        state.log.add(sevWarning, "references", "The project is read-only: this choice is " &
          "for this run only.")
    else:
      var saved = state.kept
      saved.referenceId = id
      state.keepSettings(saved)

proc shownDtMs(state: AppState): float64 =
  ## The sample interval of the file the Seismic window shows, in ms; 0 when
  ## it shows none, or the headers give none.
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layout.noInterval: return 0
  state.panels[k].layout.dtMs

func shownLengthMs*(state: AppState): float64 =
  ## The length of the longest trace of the record the Seismic window shows, in ms
  ## (samples × interval, 12 000 samples at 1 ms are 12 000 ms); 0 when it shows none, or the
  ## headers give no interval.
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layout.noInterval or
      state.panels[k].layout.samples < 2: return 0
  float64(state.panels[k].layout.samples) * state.panels[k].layout.dtMs

func shownIntervalMs*(state: AppState): float64 {.inline.} =
  ## `shownDtMs`, for the Generate dialog's default.
  state.shownDtMs

proc storeReference(state: var AppState; cmd: Command) =
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  let name = cmd.refStore.name.strip
  if name.len == 0:
    state.ignore(cmd, "a reference needs a name")
    return
  if state.refsLoaded:
    let problem = state.refs.nameProblem(name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  let i = state.findTrace(cmd.refStore.trace)
  if i < 0:
    state.ignore(cmd, "the trace is in no open file")
    return
  var s = state.sessions[i]
  let local = cmd.refStore.trace - s.base
  if s.derived:
    let oi = state.originIndex(s.diskPath)
    if oi < 0 or local notin 0 ..< state.sessions[oi].len:
      state.ignore(cmd, "the raw record is not open")
      return
    s = state.sessions[oi]
  let edits = state.editsAt(s.path)
  if cmd.refStore.phaseDeg != 0 and cmd.refStore.phaseDeg != 180:
    state.ignore(cmd, "the phase of a recorded trace is 0 or 180 degrees")
    return
  if edits.has(teKilled, local) or (s.filePtr != nil and
      state.traceRules.ruleHolds(s.filePtr[], local, rkKilled)):
    state.ignore(cmd, "the trace is killed")
    return
  if local in 0 ..< s.filePtr[].index.keys.len and s.filePtr[].index.keys[local].status == tsDead:
    state.ignore(cmd, "the trace is marked dead")
    return
  var record = NaN
  let g = s.gatherOf(local)
  if g >= 0 and g < s.records.len: record = s.records[g].record
  let span = indexedSpan(s.filePtr, local)
  discard state.jobs.submit(JobSpec(title: "Store a reference", lane: jlInteractive,
    reads: @[s.path]), storeWork(s.filePtr, s.path, s.size, local, cmd.refStore.fromMs,
    cmd.refStore.toMs, span.intervalUs, record, s.name, name, state.refsHome, local + 1,
    state.reversedOwnOrRule(s, local), edits.shiftOf(local), cmd.refStore.phaseDeg,
    state.inbox.poster))

proc generateReference(state: var AppState; cmd: Command) =
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var g = cmd.refGenerate
  if not (g.dtMs > 0): g.dtMs = state.shownDtMs
  if not (g.dtMs > 0):
    state.ignore(cmd, "no sample interval: name one, or show a file that has one")
    return
  let tooLong = sweepTooLong(g)
  if tooLong.len > 0:
    state.ignore(cmd, tooLong)
    return
  if g.name.strip.len == 0: g.name = defaultGenerateName(g)
  if state.refsLoaded:
    let problem = state.refs.nameProblem(g.name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  discard state.jobs.submit(JobSpec(title: "Generate a reference", lane: jlInteractive),
    generateWork(g, state.refsHome, state.inbox.poster))

proc pilotKey(rule: PilotRule; file, record: string; trace: int; flip: bool;
    filters, own: string): string =
  ## What a pilot of the record depends on, so a late answer is dropped and a
  ## change of its reversal, filters or own filter asks again.
  file & "|" & record & "|" & $trace & "|" & $flip & "|" & $rule.aux & "|" & $rule.trace &
    "|" & $rule.startMs & "|" & $rule.spanMs & "|" & $rule.phaseDeg & "|" & filters & "|" & own

proc shownRecord(state: AppState): tuple[i, g: int] =
  ## The file and the gather (record) the Seismic window shows; -1 for none.
  result = (-1, -1)
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layers.len == 0: return
  let i = state.shownFile(k)
  if i < 0: return
  result = (i, state.panels[k].layers[0].source.gather)

func pilotShownKey*(state: AppState): string =
  ## Which record the Seismic window shows (its file and gather): what the Generate
  ## dialog's pilot preview must follow.
  let (i, g) = state.shownRecord
  if i < 0: "" else: state.sessions[i].path & "#" & $g

proc pilotPreviewAsk(state: var AppState; cmd: Command) =
  ## The pilot `cmd.refFromRecord` would take from the record on show, read off the
  ## UI thread; what the dialog keeps until the new one is ready.
  let rule = cmd.refFromRecord
  let (i, g) = state.shownRecord
  template shown: untyped = state.pilotShown
  proc say(state: var AppState; problem, record: string; key: string) =
    inc state.pilotShown.gen
    state.pilotShown = PilotPreview(key: key, record: record, problem: problem,
      gen: state.pilotShown.gen)
  let bad = pilotProblem(rule)
  if bad.len > 0:
    state.say(bad, "", "bad")
    return
  if i < 0:
    state.say(NoFilePilot, "", "none")
    return
  let s = state.sessions[i]
  let edits = state.editsAt(s.path)
  let (trace, record, problem) = s.pilotOfRecord(g, rule, edits,
    state.traceRules)
  let flip = trace >= 0 and state.reversedOwnOrRule(s, trace)
  let key = pilotKey(rule, s.path, record, trace, flip, "",
    if trace >= 0: pilotKeyOf(edits, trace) else: "")
  if problem.len > 0:
    state.say(problem, record, key)
    return
  if shown.key == key and (shown.waiting or shown.problem.len == 0): return
  shown.key = key
  shown.waiting = true
  shown.record = record
  shown.problem = ""
  discard state.jobs.submit(JobSpec(title: "Read this record's reference", lane: jlInteractive,
    reads: @[s.path]), pilotWork(s.filePtr, s.path, s.size, trace, rule, flip,
    (if trace >= 0: edits.shiftOf(trace) else: 0.0), record, s.base + trace, 0, key,
    rule.name, state.refsHome, state.inbox.poster))

proc pilotReference(state: var AppState; cmd: Command) =
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var rule = cmd.refFromRecord
  let bad = pilotProblem(rule)
  if bad.len > 0:
    state.ignore(cmd, bad)
    return
  if rule.name.strip.len == 0: rule.name = defaultPilotName(rule)
  if state.refsLoaded:
    let problem = state.refs.nameProblem(rule.name)
    if problem.len > 0:
      state.ignore(cmd, problem)
      return
  discard state.jobs.submit(JobSpec(title: "Store a trace of each record", lane: jlInteractive),
    pilotRuleWork(rule, state.refsHome, state.inbox.poster))

proc selectReference(state: var AppState; cmd: Command) =
  let id = cmd.refId
  if id.len > 0 and state.refsLoaded and state.refs.findId(id) < 0:
    state.ignore(cmd, "there is no reference \"" & id & "\" in the archive")
    return
  state.keepChoice(cmd.origin, id)
  if id.len == 0:
    state.log.add(sevInfo, "references", NoReferenceChosen)
  else:
    let i = state.refs.findId(id)
    let name = if i >= 0: state.refs.entries[i].name else: id
    state.log.add(sevInfo, "references", "The plots use the reference \"" & name & "\".")
  if state.correlateOn:
    let k = state.findPanel(MainPanel)
    if k >= 0:
      let shown = state.shownFile(k)
      if shown >= 0:
        let path = state.sessions[shown].diskPath
        let oi = state.originIndex(path)
        if oi >= 0: state.startCorrelate(oi, keepView = state.derivedShown(path))

proc deleteReference(state: var AppState; cmd: Command) =
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.refId.len == 0:
    state.ignore(cmd, "no reference was named")
    return
  state.deleteBy[cmd.refId] = cmd.origin
  discard state.jobs.submit(JobSpec(title: "Delete a reference", lane: jlInteractive),
    deleteWork(state.refsHome, cmd.refId, state.inbox.poster))

proc renameReference(state: var AppState; cmd: Command) =
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.refId.len == 0:
    state.ignore(cmd, "no reference was named")
    return
  if cmd.refNewName.strip.len == 0:
    state.ignore(cmd, "a reference needs a name")
    return
  discard state.jobs.submit(JobSpec(title: "Rename a reference", lane: jlInteractive),
    renameWork(state.refsHome, cmd.refId, cmd.refNewName, state.inbox.poster))

proc nextRefView(state: AppState): int =
  result = 1
  var taken = true
  while taken:
    taken = false
    for w in state.refViews:
      if w.id == result:
        taken = true
        inc result

proc readPilotView(state: var AppState; wi: int; s: Session; trace: int; edits: FileEdits) =
  ## Reads the pilot of trace `trace` of `s` for the window `refViews[wi]`, with the trace's
  ## own reversal and time shift as they are now.
  template w: untyped = state.refViews[wi]
  w.waiting = true
  w.noFile = false
  w.pilotTrace = s.base + trace
  w.pilotFlip = state.reversedOwnOrRule(s, trace)
  w.pilotShiftMs = edits.shiftOf(trace)
  discard state.jobs.submit(JobSpec(title: "Read the reference " & w.name,
    lane: jlInteractive, reads: @[s.path]), pilotWork(s.filePtr, s.path, s.size, trace,
    w.pilot, w.pilotFlip, w.pilotShiftMs, w.record, s.base + trace, w.id, "", w.name,
    state.refsHome, state.inbox.poster))

proc refreshPilotViews(state: var AppState) =
  ## The View windows of pilot rules follow the pilot trace's own reversal and time shift
  ## (the correlation does), so that a window, the preview and a fixed copy always agree;
  ## one whose file was closed takes the next file shown.
  for wi in 0 ..< state.refViews.len:
    template w: untyped = state.refViews[wi]
    if w.pilot.trace <= 0 or w.waiting: continue
    if w.pilotTrace >= 0:
      let i = state.findTrace(w.pilotTrace)
      if i >= 0:
        let s = state.sessions[i]
        let edits = state.editsAt(s.path)
        if state.reversedOwnOrRule(s, w.pilotTrace - s.base) != w.pilotFlip or
            edits.shiftOf(w.pilotTrace - s.base) != w.pilotShiftMs:
          state.readPilotView(wi, s, w.pilotTrace - s.base, edits)
    elif w.noFile:
      let (si, g) = state.shownRecord
      if si >= 0:
        let s = state.sessions[si]
        let edits = state.editsAt(s.path)
        let (trace, record, problem) = s.pilotOfRecord(g, w.pilot, edits,
          state.traceRules)
        w.record = record
        w.noFile = false
        if problem.len > 0:
          w.note = problem
        else:
          w.note = ""
          state.readPilotView(wi, s, trace, edits)

proc viewReference(state: var AppState; cmd: Command) =
  ## Opens `cmd.refId` in its own window. The file under QC is not closed
  ## and no plot is retargeted.
  if not state.refsLoaded:
    state.ignore(cmd, "the reference archive is still being read")
    return
  let i = state.refs.findId(cmd.refId)
  if i < 0:
    state.ignore(cmd, "there is no reference \"" & cmd.refId & "\" in the archive")
    return
  let e = state.refs.entries[i]
  if e.isPilot:
    let id = state.nextRefView()
    let rule = pilotRuleOf(e)
    var w = RefView(id: id, refId: e.id, name: e.name, pilot: rule, pilotTrace: -1)
    let (si, g) = state.shownRecord
    if si < 0:
      w.note = NoFilePilot
      w.noFile = true
      state.refViews.add w
      return
    let s = state.sessions[si]
    let edits = state.editsAt(s.path)
    let (trace, record, problem) = s.pilotOfRecord(g, rule, edits,
      state.traceRules)
    w.record = record
    if problem.len > 0:
      w.note = problem
      state.refViews.add w
      return
    state.refViews.add w
    state.readPilotView(state.refViews.high, s, trace, edits)
    return
  if e.blocked or not singleFileName(e.file):
    state.ignore(cmd, "the reference \"" & e.name &
      "\" names a file outside the archive: it was not opened")
    return
  if e.missing:
    state.ignore(cmd, "the reference \"" & e.name & "\" has no file: it was not opened")
    return
  let id = state.nextRefView()
  state.refViews.add RefView(id: id, refId: e.id, name: e.name, waiting: true,
    fromMs: timeStart(e), dtMs: (if e.intervalUs > 0: e.intervalUs / 1000 else: 0.0))
  discard state.jobs.submit(JobSpec(title: "Read the reference " & e.name,
    lane: jlInteractive), viewWork(state.refsHome, e.file, e.id, e.name, id,
    timeStart(e), state.inbox.poster))

proc closeRefView(state: var AppState; cmd: Command) =
  let i = state.refViews.findIt(it.id == cmd.refWindow)
  if i >= 0: state.refViews.delete i

proc copyReference(state: var AppState; cmd: Command) =
  if not state.inProject:
    state.ignore(cmd, "no project is open")
    return
  let why = state.refsWritable
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if state.mainRefsHome.len == 0:
    state.ignore(cmd, "there is no main archive in this run")
    return
  if cmd.refId.len == 0:
    state.ignore(cmd, "no reference was named")
    return
  discard state.jobs.submit(JobSpec(title: "Copy a reference into the project",
    lane: jlInteractive), copyWork(state.mainRefsHome, state.refsHome, cmd.refId,
    state.inbox.poster))

proc clearGoneChoice(state: var AppState; name: string; by: CommandOrigin) =
  ## The chosen reference was deleted by `by`: the choice goes back to none.
  ## What a save writes follows `by`, not the window. An open correlation that
  ## is not frozen says the name and draws nothing. The log says to choose one
  ## in References: a correlation does not use the file's pilot. A vibrator
  ## signature does, and its note says so.
  if state.chosenRef.len == 0: return
  let sentence = referenceGone(name)
  state.keepChoice(by, "")
  state.log.add(sevInfo, "references", sentence & " " & NoReferenceChosen)
  for w in 0 ..< state.plots.len:
    if state.plots[w].view == avCorrelation and not state.plots[w].frozen:
      state.showCorrelationProblem(w, sentence, name)
    elif state.plots[w].view == avVibrator:
      state.plots[w].goneNote = sentence & " The choice is the recorded reference, or the aux reference."
      state.plots[w].result.note = state.plots[w].goneNote
      state.plots[w].reference = ""
      inc state.plots[w].revision

proc takeReferences(state: var AppState; m: sink Msg) =
  ## A reference job's result.
  let n = m.refNews
  if n.act in {raPilotShown, raViewed} and n.pilotTrace >= 0 and
      state.findTrace(n.pilotTrace) < 0:
    return # a pilot of a file closed since: dropped
  if n.act == raPilotShown:
    if n.key == state.pilotShown.key:
      inc state.pilotShown.gen
      state.pilotShown.waiting = false
      state.pilotShown.record = n.record
      state.pilotShown.problem = n.failure
      state.pilotShown.samples = @[]
      state.pilotShown.hz = n.hz
      state.pilotShown.db = n.amps
      state.pilotShown.dtMs = n.dtMs
      state.pilotShown.note = n.note
      if n.failure.len == 0:
        state.pilotShown.samples = newSeq[float32](n.ys.len)
        for k, v in n.ys: state.pilotShown.samples[k] = float32(v)
    return
  if n.act == raViewed or (n.act == raFailed and n.window > 0):
    let i = state.refViews.findIt(it.id == n.window)
    if i >= 0:
      if n.act == raFailed or n.failure.len > 0:
        state.refViews[i].waiting = false
        state.refViews[i].note = n.failure
      else:
        state.refViews[i].waiting = false
        state.refViews[i].name = n.name
        state.refViews[i].fromMs = n.fromMs
        state.refViews[i].dtMs = n.dtMs
        state.refViews[i].ys = n.ys
        state.refViews[i].hz = n.hz
        state.refViews[i].amps = n.amps
        state.refViews[i].note = ""
        if n.record.len > 0: state.refViews[i].record = n.record
        if n.pilotTrace >= 0:
          state.refViews[i].pilotTrace = n.pilotTrace
          state.refViews[i].pilotNote = n.note
          state.refViews[i].pilotTraceMs = n.pilotTraceMs
          state.refViews[i].pilotFrom = n.pilotFrom
          state.refViews[i].pilotTo = n.pilotTo
      inc state.refViews[i].revision
    if n.act == raFailed and n.failure.len > 0:
      state.log.add(sevWarning, "references", n.failure & ".")
    return
  if n.home.len > 0 and n.home == state.mainRefsHome:
    state.mainRefs = n.index
    state.mainRefsLoaded = true
  if n.home.len > 0 and n.home == state.refsHome:
    state.refs = n.index
    state.refsLoaded = true
    inc state.refsRev
  var clearedChoice = false
  if n.act == raRenamed:
    for w in state.refViews.mitems:
      if w.refId == n.id: w.name = n.name
  elif n.act == raDeleted:
    for w in state.refViews.mitems:
      if w.refId == n.id:
        w.gone = true
        w.name = n.name
        w.note = "The reference \"" & n.name & "\" was deleted."
    let by = state.deleteBy.getOrDefault(n.id, coWindow)
    state.deleteBy.del(n.id)
    if state.chosenRef == n.id:
      state.clearGoneChoice(n.name, by)
      clearedChoice = true
  if n.act == raFailed or (n.act == raListed and n.failure.len > 0):
    if n.id.len > 0: state.deleteBy.del(n.id)
    if n.failure.len > 0:
      state.log.add(sevWarning, "references", n.failure & ".")
  elif n.act == raStored:
    state.log.add(sevInfo, "references", "Stored the reference \"" & n.name & "\"" &
      n.index.lengthSaid(n.id) & ".")
  elif n.act == raGenerated:
    state.log.add(sevInfo, "references", "Generated the reference \"" & n.name & "\"" &
      n.index.lengthSaid(n.id) & ".")
  elif n.act == raRuleStored:
    state.log.add(sevInfo, "references", "Stored the reference \"" & n.name & "\", a trace of each record.")
  elif n.act == raRenamed:
    state.log.add(sevInfo, "references", "Renamed the reference to \"" & n.name & "\".")
  elif n.act == raDeleted:
    if not clearedChoice:
      state.log.add(sevInfo, "references", "Deleted the reference \"" & n.name & "\".")
  elif n.act == raCopied:
    state.log.add(sevInfo, "references", "Copied \"" & n.name & "\" into the project.")

proc refreshCompare(state: var AppState) =
  ## Asks a job for the picture. The one on screen stays until the new one
  ## arrives. A newer ask cancels the older job; a late answer is dropped.
  inc state.comparePicGen
  let gen = state.comparePicGen
  if state.comparePicJob != NoJob:
    discard state.jobs.cancel(state.comparePicJob)
  let a = state.compareA
  let b = state.compareB
  let opt = state.compareOptions
  state.comparePicJob = state.jobs.submit(JobSpec(title: "Compare the two traces",
    lane: jlInteractive), comparePictureWork(a, b, opt, gen, state.inbox.poster))

proc armCompare(state: var AppState; which: CompareWhich): uint64 =
  ## Marks `which` waiting for a new copy, and returns the generation the
  ## job must answer with. A late copy of an older ask is dropped.
  inc state.compareGen
  result = state.compareGen
  if which == cwB:
    state.compareB = CompareSlot(waiting: true, gen: result)
    state.compareJobB = NoJob
  else:
    state.compareA = CompareSlot(waiting: true, gen: result)
    state.compareJobA = NoJob
  state.refreshCompare()

proc stampCompare(state: var AppState; which: CompareWhich; path, fileName, record: string;
    trace: int) =
  if which == cwB:
    state.compareB.path = path
    state.compareB.fileName = fileName
    state.compareB.trace = trace
    state.compareB.recordText = record
  else:
    state.compareA.path = path
    state.compareA.fileName = fileName
    state.compareA.trace = trace
    state.compareA.recordText = record

proc setCompareTrace(state: var AppState; cmd: Command) =
  if cmd.compareSlot == cwBoth:
    state.ignore(cmd, "name slot A or slot B")
    return
  let i = state.findTrace(cmd.compareTrace)
  if i < 0:
    state.ignore(cmd, "the trace is in no open file")
    return
  let s = state.sessions[i]
  let local = cmd.compareTrace - s.base
  if local < 0 or local >= s.len:
    state.ignore(cmd, "the trace is in no open file")
    return
  let gen = state.armCompare(cmd.compareSlot)
  state.stampCompare(cmd.compareSlot, s.path, s.name, recordText(s, local), local + 1)
  let own = state.shownOwnAt(s.path, local)
  let filt = if own.has: own.filter else: OwnFilter()
  let reversed = state.traceReversed(s, local)
  let shiftMs = state.editsAt(s.path).shiftOf(local)
  let job = state.jobs.submit(JobSpec(title: "Copy a trace for compare", lane: jlInteractive,
    reads: @[s.path]), compareTraceWork(s.filePtr, s.path, s.size, local, filt, reversed,
    shiftMs, gen, state.inbox.poster))
  if cmd.compareSlot == cwB: state.compareJobB = job else: state.compareJobA = job

proc setCompareRef(state: var AppState; cmd: Command) =
  if cmd.compareSlot == cwBoth:
    state.ignore(cmd, "name slot A or slot B")
    return
  if not state.refsLoaded:
    state.ignore(cmd, "the reference archive is still being read")
    return
  let i = state.refs.findId(cmd.compareRef)
  if i < 0:
    state.ignore(cmd, "there is no reference \"" & cmd.compareRef & "\" in the archive")
    return
  let e = state.refs.entries[i]
  if e.isPilot:
    state.ignore(cmd, "the reference \"" & e.name & "\" is a trace of each record, not " &
      "one waveform: store it as a fixed reference first")
    return
  if e.blocked or not singleFileName(e.file):
    state.ignore(cmd, "the reference \"" & e.name & "\" names a file outside the archive")
    return
  if e.missing:
    state.ignore(cmd, "the reference \"" & e.name & "\" has no file")
    return
  var fileName = e.name
  var trace = 1
  var record = ""
  if not e.origin.generated:
    if e.origin.fileName.len > 0: fileName = e.origin.fileName
    if e.origin.trace > 0: trace = e.origin.trace
    if e.origin.record == e.origin.record and abs(e.origin.record) < 1e15:
      record = "FFID " & $int64(e.origin.record)
  let gen = state.armCompare(cmd.compareSlot)
  state.stampCompare(cmd.compareSlot, "", fileName, record, trace)
  let job = state.jobs.submit(JobSpec(title: "Copy a reference for compare",
    lane: jlInteractive), compareRefWork(state.refsHome / e.file, gen, timeStart(e),
    state.inbox.poster))
  if cmd.compareSlot == cwB: state.compareJobB = job else: state.compareJobA = job

proc setCompare(state: var AppState; cmd: Command) =
  if cmd.compareRef.len > 0: state.setCompareRef(cmd)
  else: state.setCompareTrace(cmd)

proc clearCompare(state: var AppState; cmd: Command) =
  if cmd.compareSlot in {cwA, cwBoth}:
    state.compareA = CompareSlot()
    state.compareJobA = NoJob
  if cmd.compareSlot in {cwB, cwBoth}:
    state.compareB = CompareSlot()
    state.compareJobB = NoJob
  state.refreshCompare()

proc swapCompare(state: var AppState) =
  swap(state.compareA, state.compareB)
  swap(state.compareJobA, state.compareJobB)
  state.refreshCompare()

proc showCompare(state: var AppState; cmd: Command) =
  state.compareOptions = cmd.compareShow
  state.refreshCompare()

proc setSubfolders(state: var AppState; cmd: Command) =
  ## "Include subfolders": kept in the open project, else in the settings (an
  ## agent's choice is for the session only), and the folder listed again when
  ## the choice changed.
  if cmd.subfolders == state.includesSubfolders: return
  if state.project.dir.len > 0:
    state.commitKept(cmd.origin, knChange):
      state.subfolderOverlay = Overlay[bool](on: true, value: cmd.subfolders)
    do:
      state.project.doc.includeSubfolders = cmd.subfolders
      state.subfolderOverlay.on = false
      if not state.project.readOnly: state.projectChanged()
  else:
    state.change(cmd.origin, x): x.files.subfolders = cmd.subfolders
  template f: untyped = state.files
  if f.title.len > 0:
    let paths = if f.folder.len > 0: @[f.folder] else: f.asked
    if paths.len > 0: state.startListing(paths, f.title, f.folder, state.listedBy)

proc submitTreat(state: var AppState; path: string; hashing: bool) =
  ## Starts the look-up of the content that keeps what the user forced for the file at `path`
  ## (`treatWork`), made when there is none.
  let job = state.jobs.submit(JobSpec(title: "Remember what " & path.extractFilename &
    " is treated as", lane: if hashing: jlHashes else: jlInteractive, auto: true),
    treatWork(path, state.recordsAccess, hashing, state.inbox.poster))
  state.treatJobs[path] = job
  state.memoryWork.add job

proc storeTreat(state: var AppState; c: ContentId; path: string) =
  ## Hands the store thread the parts of the user's choice for the file at `path` changed
  ## since they were last handed over (`treatParts`), as they are now, for content `c`: each
  ## part a write of its own, so another program's choice of another part stays.
  var parts: set[TreatPart] = {}
  discard state.treatParts.pop(path, parts)
  if parts == {} or not state.recordsOn: return
  let t = state.treatsKept.getOrDefault(path)
  let now = nsOf(getTime())
  var ops: seq[WriteOp] = @[]
  for p in parts: ops.add treatOp(c, p, partValue(t, p), now)
  discard state.sendRecords(ops, rwTreat, c, path)

proc rememberTreat(state: var AppState; path: string) =
  ## Has the user's choice for the file at `path` kept with its content: at once for an open
  ## file bound to one (made first for a new one); once it is decided for an open file being
  ## checked (`confirm`, `becomeNew`); else by a look-up (`submitTreat`), unless one is under
  ## way for the file, whose answer hands over the choice as it is then.
  if not state.recordsOn: return
  let i = state.rememberedAt(path)
  if i >= 0 and state.remembered[i].state != rsSession:
    case state.remembered[i].state
    of rsConfirmed: state.storeTreat(state.remembered[i].content, path)
    of rsNew: state.makeContent(i)
    else: discard
  elif path notin state.treatJobs: state.submitTreat(path, hashing = false)

proc treatAs(state: var AppState; cmd: Command) =
  ## `ckTreatAs`: forces, or gives back to the file, the kind and the order a file is treated as,
  ## and has the choice remembered for the file (its document in the store, found by its
  ## identity, made on demand: `treatWork`).
  let path = canonical(cmd.treatPath)
  let words = state.checkingWords(path)
  if words.len > 0: # (a choice for a file not decided yet: on which content?)
    state.ignore(cmd, "its choice waits: " & words)
    return
  # a seismic file of the list, or one open: known to be there and to be seismic without a look
  # at the disk here
  let listed = state.files.find(path)
  if not (listed >= 0 and state.files.entries[listed].kind.isSeismic or
      state.sessions.anyIt(it.path == path and not it.derived)):
    state.ignore(cmd, path & " is not a seismic file listed in Files or open")
    return
  let kept = keeps(cmd.origin)
  var t = (if kept: state.treatsKept else: state.treats).getOrDefault(path)
  let before = t
  var bad = ""
  if cmd.treatKind == "automatic": t.kind = none(RecordingKind)
  elif cmd.treatKind.len > 0:
    var k: RecordingKind
    if parseKindName(cmd.treatKind, k): t.kind = some k
    else: bad = cmd.treatKind & " is not a kind (shot, continuous, sliced or automatic)"
  if cmd.treatGrouping == "automatic": t.grouping = none(TraceGrouping)
  elif cmd.treatGrouping.len > 0:
    var g: TraceGrouping
    if parseGroupingName(cmd.treatGrouping, g): t.grouping = some g
    else: bad = cmd.treatGrouping & " is not a grouping (none, flag, component or automatic)"
  if cmd.treatSubSort == "automatic": t.subSort = none(TraceSubSort)
  elif cmd.treatSubSort.len > 0:
    var s: TraceSubSort
    if parseSubSortName(cmd.treatSubSort, s): t.subSort = some s
    else: bad = cmd.treatSubSort & " is not a sort (station, time or automatic)"
  if bad.len > 0:
    state.ignore(cmd, bad)
    return
  if cmd.treatKind.len == 0 and cmd.treatGrouping.len == 0 and cmd.treatSubSort.len == 0:
    state.ignore(cmd, "nothing was given to treat the file as")
    return
  # (the user's own choice picked again after an agent's: the agent's goes; and the user's is
  # written whatever this run knew: another viewSEG may have set the part since)
  if t == before and state.treats.getOrDefault(path) == t and not kept: return
  state.treatsTouched.incl path
  var named: set[TreatPart] = {}
  if cmd.treatKind.len > 0: named.incl tpKind
  if cmd.treatGrouping.len > 0: named.incl tpGrouping
  if cmd.treatSubSort.len > 0: named.incl tpSubSort
  state.treatsOwn[path] = state.treatsOwn.getOrDefault(path) + named
  if kept: state.treatsOwnKept[path] = state.treatsOwnKept.getOrDefault(path) + named
  if path in state.treatsPending: # (what this command names is the user's now)
    let rest = state.treatsPending[path].merged(TreatAs(), named)
    if rest.isSet: state.treatsPending[path] = rest else: state.treatsPending.del path
  if t.isSet: state.treats[path] = t else: state.treats.del path
  if kept:
    if t.isSet: state.treatsKept[path] = t else: state.treatsKept.del path
  if listed >= 0:
    state.showTreat(state.files.entries[listed])
    state.files.changedAt(listed)
  if kept:
    var parts = state.treatParts.getOrDefault(path)
    if cmd.treatKind.len > 0: parts.incl tpKind
    if cmd.treatGrouping.len > 0: parts.incl tpGrouping
    if cmd.treatSubSort.len > 0: parts.incl tpSubSort
    state.treatParts[path] = parts
    state.rememberTreat(path)

proc takeTreated(state: var AppState; m: sink Msg) =
  ## Which content keeps what the user forced for a file (`treatWork`): the choice as it is
  ## now is handed to the store thread (`storeTreat`); an open file of that stamp with no
  ## content yet is bound to it. The hash of every byte, when it was needed, is taken on its
  ## lane first.
  let path = m.treatPath
  let name = path.extractFilename
  if state.treatJobs.getOrDefault(path) == m.job: state.treatJobs.del path
  if m.treatHash:
    if path notin state.treatJobs:
      state.submitTreat(path, hashing = true)
  elif m.treatFailure.len > 0:
    state.log.add(sevWarning, name, "What " & name & " is treated as is kept for this session " &
      "only: " & m.treatFailure & ".")
  elif m.treatContent != NoContent:
    let c = m.treatContent
    let i = state.rememberedAt(path)
    if i >= 0:
      template r: untyped = state.remembered[i]
      if r.state == rsNew and r.content == NoContent and r.making == NoRequest and
          r.identity.size == m.treatIdentity.size and
          r.identity.quick == m.treatIdentity.quick and r.modified == m.treatModified:
        (r.state, r.content) = (rsConfirmed, c)
        if int64(c) notin state.bound: state.bound[int64(c)] = Bound(savedRev: -1)
    state.storeTreat(c, path)

proc setCompareWindow(state: var AppState; cmd: Command) =
  state.compareOpen = cmd.compareOpen

proc fillCompare(slot: var CompareSlot; n: CompareNews) =
  slot.waiting = false
  if n.failure.len > 0:
    slot.filled = false
    slot.problem = n.failure
    slot.samples.setLen 0
    return
  slot.filled = true
  slot.problem = ""
  slot.samples = n.samples
  slot.dtMs = n.dtMs
  slot.t0Ms = n.t0Ms
  slot.fromMs = n.fromMs
  slot.toMs = n.toMs
  if n.channelText.len > 0: slot.channelText = n.channelText
  if n.stationText.len > 0: slot.stationText = n.stationText
  slot.reversed = n.reversed
  slot.filtered = n.filtered
  slot.filterWords = n.filterWords
  slot.shiftWords = n.shiftWords

proc takeComparePicture(state: var AppState; m: sink Msg) =
  ## The picture a job worked out. One the user has since replaced is
  ## dropped. A typed shift is stored as the whole-sample time applied, so
  ## the box shows that.
  if m.comparePicGen != state.comparePicGen: return
  if not state.compareOptions.shiftMs.isNaN and not m.comparePicture.appliedShiftMs.isNaN:
    state.compareOptions.shiftMs = m.comparePicture.appliedShiftMs
  state.comparePicture = move m.comparePicture
  if state.comparePicJob == m.job: state.comparePicJob = NoJob
  inc state.compareRevision

proc takeCompare(state: var AppState; m: sink Msg) =
  ## A compare job's copy. A generation that is no longer the slot's is a
  ## copy the user has since replaced, and is dropped.
  let n = m.compareNews
  if state.compareA.waiting and state.compareA.gen == n.gen:
    state.compareA.fillCompare(n)
  elif state.compareB.waiting and state.compareB.gen == n.gen:
    state.compareB.fillCompare(n)
  else:
    return
  state.refreshCompare()
  if state.compareA.filled and state.compareB.filled and not state.compareA.waiting and
      not state.compareB.waiting:
    state.compareOpen = true
  if n.failure.len > 0:
    state.log.add(sevWarning, "compare", n.failure & ".")

proc setCorrelate(state: var AppState; cmd: Command) =
  ## Shows the correlated record of the file the Seismic window shows, or the raw one.
  if not cmd.correlate:
    if state.correlateOn: state.stopCorrelate()
    return
  state.correlateOn = true
  let k = state.findPanel(MainPanel)
  if k < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  let shown = state.shownFile(k)
  if shown < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  let path = state.sessions[shown].diskPath
  let oi = state.originIndex(path)
  if oi < 0:
    state.sayCorrelate("Open a file to correlate")
    return
  state.startCorrelate(oi, keepView = state.derivedShown(path))

const AuxRefused = {ckGather, ckShowFile, ckShowTrace, ckSort, ckFilter, ckProcessing,
  ckDisplayPreset, ckOwnFilter, ckTimeShift, ckPrepare, ckOpenPair, ckCorrelate}
  ## what the Aux window's panel does not take: it follows the Seismic window's record and
  ## shows the auxiliary traces as recorded, with no filter, sort or preset

proc cutGatherCmd(state: var AppState; cmd: Command) =
  ## Starts the cut of the shown recording at the shots of a loaded log.
  let why = state.cutProblem()
  if why.len > 0:
    state.ignore(cmd, why)
    return
  if cmd.cutLog notin 0 ..< state.shotLogs.len:
    state.ignore(cmd, "there is no such shot log")
    return
  if cmd.cutDest.len == 0:
    state.ignore(cmd, "no file name was given")
    return
  let shots = shotsInTime(state.shotLogs[cmd.cutLog].view.rows)
  if shots.shots.len == 0:
    state.ignore(cmd, "the shot log has no shot with a time")
    return
  let s = state.sessions[state.shownFile(state.findPanel(MainPanel))]
  let dest = canonical(cmd.cutDest)
  var others: seq[string] = @[]
  for x in state.sessions: others.add x.diskPath
  state.cutSink = CutSink()
  state.cutOutcome = ""
  state.cutPath = ""
  var opts = cmd.cutOptions
  opts.treatKind = state.treatInForce(s.path).kind # what the user forced for the file
  opts.logName = extractFilename(state.shotLogs[cmd.cutLog].source)
  if opts.logName.len == 0: opts.logName = state.shotLogs[cmd.cutLog].name
  state.cutJob = state.jobs.submit(cutGatherSpec(s.diskPath, dest),
    cutGatherWork(s.filePtr, s.diskPath, dest, shots, opts, state.cutSink, others))

proc exportShotSpsCmd(state: var AppState; cmd: Command) =
  ## Starts the write of a loaded shot log's source points as an SPS file.
  if state.spsJob != NoJob:
    state.ignore(cmd, "an SPS export is already running")
    return
  if cmd.spsLog notin 0 ..< state.shotLogs.len:
    state.ignore(cmd, "there is no such shot log")
    return
  if cmd.spsDest.len == 0:
    state.ignore(cmd, "no file name was given")
    return
  let dest = canonical(cmd.spsDest)
  if fs.fileExists(dest) or fs.dirExists(dest):
    state.ignore(cmd, extractFilename(dest) & " already exists; choose a new name")
    return
  state.spsSink = SpsSink(dest: dest)
  state.spsLogId = state.shotLogs[cmd.spsLog].id
  state.spsOutcome = ""
  state.spsPath = ""
  state.spsJob = state.jobs.submit(spsExportSpec(dest),
    spsExportWork(state.shotLogs[cmd.spsLog].view, cmd.spsOptions, dest, state.spsSink))

proc watchRecording*(state: var AppState; wanted: bool) =
  ## Keeps a job reading the shown file as a recording (`describeRecording`)
  ## while `wanted` (the cut dialog is open) or while the Files panel does not know the
  ## file's kind (it was too large to be opened for it, `ksNotKnown`, or is multiplexed,
  ## `ksMultiplexed`; the facts give the
  ## row its kind): started once its keys are read
  ## and again when the shown file or its keys change, cancelled when no longer
  ## wanted or the file changes. Call it every frame; it does nothing when
  ## nothing changed.
  let shown = state.shownFile(state.findPanel(MainPanel))
  let row = if shown >= 0: state.files.find(state.sessions[shown].path) else: -1
  let rowAsks = row >= 0 and state.files.entries[row].kindState in {ksNotKnown, ksMultiplexed}
  let usable = (wanted or rowAsks) and shown >= 0 and not state.sessions[shown].derived and
    not state.sessions[shown].isSignature and state.sessions[shown].filePtr[].hasKeys
  let key = if usable: (int(state.sessions[shown].id), state.sessions[shown].keysRevision,
                state.vendor.gen)
            else: (-1, 0, 0)
  if state.recJob != NoJob and (not usable or key != state.recKey):
    discard state.jobs.cancel(state.recJob)
    state.recJob = NoJob
    state.recSink = nil
  if not usable:
    state.recHave = false
    state.recKey = key
  elif state.recJob == NoJob and (key != state.recKey or not state.recHave):
    let s = state.sessions[shown]
    let dtMs = seismicDtMs(s.filePtr)
    state.recKey = key
    state.recPath = s.path
    state.recHave = false
    if dtMs.isNaN or dtMs <= 0:
      # the answer for this key: not asked again, so no trace is walked every frame
      state.recFacts = RecordingFacts()
      state.recWhy = NoSampleIntervalWords
      state.recHave = true
    else:
      state.recSink = RecordingSink()
      state.recJob = state.jobs.submit(JobSpec(title: "Read " & s.name & " as a recording",
        lane: jlBackground, reads: @[s.diskPath]),
        recordingFactsWork(s.filePtr, s.diskPath, dtMs, currentVendors(), state.recSink))

proc watchVendorFields*(state: var AppState) =
  ## Keeps the vendor fields of the files the panels show listed, for the display-line menu
  ## (`vendorFields`): one job at a time lists the fields of the first shown file that has no
  ## answer for the vendor maps in force. A list of the maps of an older load, or of a file no
  ## panel shows, is let go; a job whose file is no longer shown, or whose maps were replaced, is
  ## cancelled. Call it every frame; it does nothing when nothing changed.
  var shown: seq[int] = @[] # the indices in `sessions` of the files shown
  var ids: seq[SessionId] = @[]
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and i notin shown and not state.sessions[i].isSignature:
      shown.add i
      ids.add state.sessions[i].id
  state.vfLists.keepItIf(it.vendors == state.vendor.gen and it.session in ids)
  if state.vfJob != NoJob and (state.vfKey.vendors != state.vendor.gen or
      state.vfKey.session notin ids):
    discard state.jobs.cancel(state.vfJob)
    state.vfJob = NoJob
  if state.vfJob == NoJob:
    for i in shown:
      let s = state.sessions[i]
      if state.vendorFields(s.id).isNone:
        state.vfKey = (s.id, state.vendor.gen)
        state.vfJob = state.jobs.submit(JobSpec(title: "List the vendor fields of " & s.name,
          lane: jlBackground, reads: @[s.diskPath]),
          vendorFieldsWork(s.filePtr, s.id, state.vendor.gen, currentVendors(),
            state.inbox.poster))
        break

proc dropOldRecords(state: var AppState) =
  ## Nothing that holds ids, rows or pending answers of the database just replaced may be
  ## applied to the new one. The Records window lists seismic gathers, not database rows.
  ## `editImports` names files whose edits are read in, not row ids. `remembered`, `bound`
  ## and `parked` are cleared by `rebindRecords` when the new database is opened.
  if state.memoryJob != NoJob: discard state.jobs.cancel(state.memoryJob)
  state.memoryJob = NoJob
  state.memoryExpect = NoJob
  for r in state.memoryList.records: state.memoryRetired.incl r.doc
  for list in state.earlier.values:
    for x in list: state.memoryRetired.incl x.doc
  for job in state.memoryLooks:
    discard state.jobs.cancel(job)
  state.memoryLooks.setLen 0
  state.lookGiven.setLen 0
  state.memoryList = MemoryList(revision: state.memoryList.revision + 1)
  state.earlier.clear()
  state.earlierSaid.clear()
  state.recRequests.clear()

proc dropImportedEdits(state: var AppState) =
  ## The replaced database's edits, kills, marks and undo are gone. Open files show the copy.
  for e in state.edits.mvalues: e.forget()
  state.edits.clear()
  state.editKey.clear()
  inc state.editsMoved

proc finishImport(state: var AppState; entry: sink LogEntry) =
  ## The import job's control log: clear the hold, and reopen only the project that asked.
  let source = entry.source
  entry.source = "project"
  state.importHold = false
  if state.project.dir == state.importFolder and state.importFolder.len > 0:
    if source == ImportSwapped:
      state.dropOldRecords()
      state.dropImportedEdits()
      state.importReopenOnClose = false
      state.adoptRecords(force = true)
      for s in state.sessions:
        if not s.derived: state.editsChanged(s.path)
    elif source == ImportReopen or source == ImportCloseLeft:
      state.importReopenOnClose = false
      state.adoptRecords(force = true)
    elif source == ImportCloseLater:
      state.importReopenOnClose = true
      state.importReopenStore = state.recordsStore
    elif source == ImportIdle:
      state.importReopenOnClose = false
  state.askFolderCopy()
  state.log.add(entry)

proc importDatabase(state: var AppState; cmd: Command) =
  ## `ckImportDatabase`: replace the local records database with the folder's copy.
  ## Unconfirmed does nothing and is not logged. An agent is asked first (`askPass`).
  if cmd.origin != coAgent and not cmd.confirmed: return
  if cmd.origin == coAgent and state.askPass <= 0:
    state.ignore(cmd, "an import is asked first")
  elif not state.inProject:
    state.ignore(cmd, "no project is open")
  elif state.project.readOnly:
    state.ignore(cmd, "the project is open read-only (" & state.project.whyReadOnly & ")")
  elif not isProjectId(state.project.doc.id):
    state.ignore(cmd, "the project has no id")
  elif state.backupRunning:
    state.ignore(cmd, "a backup is already running")
  elif state.importRunning:
    state.ignore(cmd, "an import is already running")
  elif not state.recordsOn:
    state.ignore(cmd, "the records database is not open")
  else:
    state.importHold = true
    state.importFolder = state.project.dir
    state.importPath = state.recordsPath
    discard state.diskIo
    state.importJob = state.jobs.submit(
      JobSpec(title: "Import the records database", lane: jlBackground),
      importDatabaseWork(state.importFolder, state.importPath, state.project.doc.id,
        state.recordsAccess, addr state.disk, state.inbox.poster))

proc backupDatabase(state: var AppState; cmd: Command) =
  ## `ckBackupDatabase`: a background job copies the open project's records database into
  ## the project folder as `records.vsdb`. The folder and the database are the ones open
  ## now; a later close does not retarget the copy.
  if not state.inProject:
    state.ignore(cmd, "no project is open")
  elif state.project.readOnly:
    state.ignore(cmd, "the project is open read-only (" & state.project.whyReadOnly & ")")
  elif state.backupRunning:
    state.ignore(cmd, "a backup is already running")
  elif state.importRunning:
    state.ignore(cmd, "an import is already running")
  elif not state.recordsOn:
    state.ignore(cmd, "the records database is not open")
  else:
    let folder = state.project.dir
    let local = state.recordsPath.parentDir
    discard state.diskIo
    state.backupJob = state.jobs.submit(
      JobSpec(title: "Backup the records database", lane: jlBackground),
      backupDatabaseWork(folder, local, state.project.doc.id, state.recordsAccess,
        addr state.disk, state.inbox.poster))

proc applyCommand(state: var AppState; cmd: Command) =
  if cmd.kind in AuxRefused:
    let a = state.findPanel(cmd.panel)
    if a >= 0 and state.panels[a].role == prAux:
      state.ignore(cmd, $cmd.panel & " is the Aux window: it follows the Seismic window's " &
        "record and shows the auxiliary traces as recorded, so it takes no " & $cmd.kind)
      return
  case cmd.kind
  of ckOpen:
    if cmd.paths.len == 0: state.ignore(cmd, "no file was named")
    for given in cmd.paths:
      if given.len == 0:
        state.ignore(cmd, "a file name was empty")
        continue
      let path = canonical(given)
      let name = path.extractFilename
      if state.sessions.anyIt(it.path == path):
        state.log.add(sevInfo, name, name & " is already open.")
      elif state.opening.anyIt(it.path == path and not it.unwanted):
        state.log.add(sevInfo, name, name & " is already being opened.")
      else:
        let job = state.jobs.submit(JobSpec(title: "Open " & name, lane: jlInteractive,
          reads: @[path]), openFileWork(path, state.inbox.poster,
          indexCacheFile(state.indexCache, path), lines = state.settings.join,
          choice = state.openChoiceOf(path), pair = state.pairArgOf(path),
          place = state.placeOfSurvey(path)))
        state.opening.add Pending(job: job, path: path, by: cmd.origin)
  of ckBrowse:
    var paths: seq[string]
    for p in cmd.paths:
      if p.len > 0: paths.add canonical(p)
    if paths.len == 0: state.ignore(cmd, "no file or folder was named")
    else:
      # A copy: as an argument beside `paths`, `paths[0]` would be moved.
      let title = if paths.len == 1: paths[0] else: $paths.len & " chosen files"
      state.loadNamed = paths # the survey files among them are loaded once listed
      state.startListing(paths, title, "", cmd.origin)
      state.quietScan = if cmd.quiet: state.files.job else: NoJob
      state.showFound = if cmd.showFirst: MainPanel else: NoPanel
  of ckShowTrace:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif cmd.path.len == 0 or cmd.traceIndex < 0: state.ignore(cmd, "no trace was named")
    else:
      let path = canonical(cmd.path)
      var i = -1
      for j, s in state.sessions:
        if s.path == path: i = j
      if i >= 0:
        state.jump = ("", -1, -1)
        state.showTrace(k, i, cmd.traceIndex, cmd.recordIndex)
      else: # opened first, then shown
        state.jump = (path, cmd.traceIndex, cmd.recordIndex)
        state.showPath(k, path, by = cmd.origin)
  of ckExportLog:
    if not state.refusedExport(cmd):
      # The disk thread makes the lines: 10 000 of them take a tenth of a second.
      var entries = newSeqOfCap[LogEntry](state.log.len)
      for e in state.log: entries.add e
      state.diskIo.replace(cmd.docPath, "", "the exported messages",
        done = "Messages exported to " & cmd.docPath & ".", entries = entries)
  of ckShowFile:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif cmd.path.len == 0: state.ignore(cmd, "no file was named")
    else:
      let path = canonical(cmd.path)
      let e = state.files.find(path)
      let r = state.rememberedAt(path)
      if r >= 0: state.checkAgain(r) # (a check that stopped goes on: the file shown again)
      if e >= 0 and state.files.entries[e].kind.isSurvey:
        state.loadSurvey(path) # a survey file: into the survey, the plot stays
      else:
        state.jump = ("", -1, -1) # another choice than a message's trace
        if cmd.panel == MainPanel: state.showFound = NoPanel # the user chose
        state.showPath(k, path, by = cmd.origin)
      let folder = path.parentDir
      if cmd.listFolder and state.files.folder != folder:
        state.startListing(@[folder], folder, folder, cmd.origin)
  of ckClose:
    let i = state.findSession(cmd.file)
    if i < 0: state.ignore(cmd, $cmd.file & " is not open")
    else: state.closeSession(i)
  of ckCancelJob:
    let job = state.jobs.info(cmd.job)
    if job.isNone: state.ignore(cmd, $cmd.job & " is not listed")
    elif state.jobs.cancel(cmd.job): discard
    elif job.get.spec.cancellable or job.get.state notin {jsQueued, jsRunning}:
      state.ignore(cmd, $cmd.job & " has finished")
    else: state.ignore(cmd, "\"" & job.get.spec.title & "\" cannot be cancelled")
  of ckReorderJob:
    if not state.jobs.reorder(cmd.reordered, cmd.position):
      state.ignore(cmd, $cmd.reordered & " is not queued")
  of ckRemoveJob:
    let job = state.jobs.info(cmd.job)
    if job.isNone: state.ignore(cmd, $cmd.job & " is not listed")
    elif state.jobs.remove(cmd.job):
      # A queued job never runs now, so it never finishes either: an open
      # left waiting would refuse every later open of its file.
      if job.get.state == jsQueued:
        state.underlayJobEnded(cmd.job)
        for i, p in state.opening:
          if p.job == cmd.job:
            state.endOpening(i, jsCancelled)
            break
    elif job.get.state in {jsQueued, jsRunning} and not job.get.spec.cancellable:
      state.ignore(cmd, "\"" & job.get.spec.title & "\" cannot be removed before it has run")
    else: state.ignore(cmd, $cmd.job & " is running; cancel it first")
  of ckGather:
    state.goToGather(cmd)
  of ckFilter:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif state.panels[k].layers.len == 0: state.ignore(cmd, $cmd.panel & " shows nothing")
    elif not (cmd.filter.seismic or cmd.filter.auxiliary):
      state.ignore(cmd, "a plot shows seismic or auxiliary traces, or both")
    elif not keepsOne(state.panels[k].componentCodes, cmd.filter.components):
      state.ignore(cmd, "a plot keeps at least one component on")
    elif cmd.filter != state.panels[k].layers[0].filter:
      # The record's traces again, through the new filter, at the same scales.
      # Seismic / Aux is a way of looking, kept for the next plot as the
      # display is; which components are off stays with this file only.
      let was = state.panels[k].layers[0].filter
      state.panels[k].layers[0].filter = cmd.filter
      if cmd.filter.seismic != was.seismic or cmd.filter.auxiliary != was.auxiliary or
          cmd.filter.templateOnly != was.templateOnly:
        state.change(cmd.origin, s):
          s.plot.seismic = cmd.filter.seismic
          s.plot.auxiliary = cmd.filter.auxiliary
          s.plot.templateOnly = cmd.filter.templateOnly
      state.newSource(k)
  of ckView:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    else:
      # Never a view past the data, whoever asks (the frontend keeps its
      # own views inside already).
      var v = cmd.view
      if state.panels[k].layout.traces > 0:
        v = kept(v, state.panels[k].viewLimits(v.columns))
      if v != state.panels[k].view:
        if cmd.remember: state.remember(k)
        state.panels[k].view = v
        state.requestView(k)
        state.settleGain(k, cmd.origin)
  of ckBack:
    # Nothing to go back to is not a mistake: the control is only disabled.
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif state.panels[k].back.len > 0:
      template p: untyped = state.panels[k]
      var v = p.back.pop()
      v.columns = p.view.columns # the plot's size is its own
      v.rows = p.view.rows
      p.view = kept(v, p.viewLimits(v.columns)) # the limits of the mode drawn now
      inc p.jumps
      inc p.revision
      state.requestView(k)
      state.settleGain(k, cmd.origin)
  of ckSettings:
    let (s, dropped) = cleaned(cmd.settings)
    if dropped > 0:
      state.log.add(sevWarning, "settings", $dropped & " of the settings given could not " &
        "be used (a calibration that is not a positive number, an entry given twice, a " &
        "sort preset without a name or keys) and were left out.")
    let follow = s.files.followLatest and not state.settings.files.followLatest
    let raw = s.carriesRaw != state.settings.carriesRaw or
      s.amplitudeIn != state.settings.amplitudeIn
    # The settings a window sends are those in effect with its change: only
    # that change is the user's (what an agent changed meanwhile is not).
    let scaled = not sameScale(s.forceScale, state.settings.forceScale)
    state.change(cmd.origin, x): x = carried(x, state.settings, s)
    if scaled:
      # a signature file's force scale changed: its Vibrator windows are worked out again
      for w in 0 ..< state.plots.len:
        if state.plots[w].view == avVibrator and state.vibSignature(w) != sgNone:
          discard state.askPlot(w)
    if follow: state.followNewest() # the newest file whole now, at once
    state.prepareNext() # (turned on or off)
    if raw: # the tiles carry their raw samples, or no longer: made again from the samples held
      for k in 0 ..< state.panels.len: state.resample(k)
    state.followMap()
  of ckExportSettings:
    if not state.refusedExport(cmd):
      state.diskIo.replace(cmd.docPath, settingsDocument(state.kept),
        "the exported settings", done = "Settings exported to " & cmd.docPath & ".")
  of ckImportSettings:
    if cmd.docPath.len == 0: state.ignore(cmd, "no file was named")
    else:
      state.diskIo.read(cmd.docPath, rpImportSettings, MaxNifBytes)
      state.importsBy.add cmd.origin
  of ckRememberPlace:
    if cmd.placeName.len == 0 or cmd.placePath.len == 0:
      state.ignore(cmd, "no picker or folder was named")
    elif state.settings.pickerPlaces.folderOf(cmd.placeName) != cmd.placePath:
      state.change(cmd.origin, s): s.pickerPlaces.remember(cmd.placeName, cmd.placePath)
  of ckLayout:
    if cmd.arrangement != state.arrangement:
      state.arrangement = cmd.arrangement
      if keeps(cmd.origin):
        inc state.layoutRev
        state.layoutAt = getMonoTime()
  of ckSaveLayout:
    let why = layoutNameProblem(cmd.layoutName)
    if why.len > 0: state.ignore(cmd, why)
    elif state.configDir.len == 0: state.ignore(cmd, "layouts are not kept in this run")
    elif state.arrangement.len == 0: state.ignore(cmd, "the window layout is not known yet")
    else: state.saveNamed(cmd.layoutName.strip, state.arrangement)
  of ckLoadLayout, ckImportLayout:
    if cmd.docPath.len == 0: state.ignore(cmd, "no file was named")
    else:
      state.diskIo.read(cmd.docPath, (if cmd.kind == ckLoadLayout: rpLoadLayout
        else: rpImportLayout), MaxNifBytes)
  of ckExportLayout:
    if state.refusedExport(cmd): discard
    elif state.arrangement.len == 0: state.ignore(cmd, "the window layout is not known yet")
    else:
      state.diskIo.replace(cmd.docPath, layoutDocument(Layout(
        name: cmd.docPath.splitFile.name, imgui: state.arrangement,
        windows: state.keptWindows)), "the exported layout",
        done = "Layout exported to " & cmd.docPath & ".")
  of ckResetSettings:
    let file = state.settingsFile
    if file.len > 0:
      # Not a name asked for before: the disk thread may not have written
      # that backup yet, and a second reset must not write over the first's.
      # The disk thread picks a name no file has (`fresh`): this thread never
      # looks at the disk, and a second reset never writes over the first's.
      state.diskIo.replace(backupName(file, now()), settingsDocument(state.kept),
        "a copy of the settings", done = "The settings before the reset are kept in ",
        fresh = true)
      state.log.add(sevInfo, "settings", "Settings reset to their defaults; a copy of the " &
        "settings before is kept beside them.")
    else:
      state.log.add(sevInfo, "settings", "Settings reset to their defaults.")
    state.change(cmd.origin, s):
      let was = s
      s = state.defaults
      s.recentFiles = was.recentFiles # memory, not preferences
      s.recentFolders = was.recentFolders
      s.pickerPlaces = was.pickerPlaces
      s.shotLayouts = was.shotLayouts
      s.window = was.window
  of ckDisplay:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif state.panels[k].layers.len == 0: state.ignore(cmd, $cmd.panel & " shows nothing")
    else:
      template p: untyped = state.panels[k]
      let was = p.layers[0].display
      let wasLimits = p.viewLimits(p.view.columns)
      let aux = p.role == prAux
      # whoever sent it: the settings file takes it as it is; the Aux window's is wiggles
      # with the gain types it offers
      let d = if aux: cmd.display.bounded.forAux else: cmd.display.bounded
      p.layers[0].display = d
      inc p.revision
      if d.orientation != was.orientation:
        # Turned: the same traces and times, the plot's pixels along each
        # the other way round until the window says what they are now.
        swap(p.view.columns, p.view.rows)
      # what this command changed in the display; a new mode leaves the
      # gain as the user had it, whatever an agent made it meanwhile
      var kept = remembered(d)
      if not aux and p.look != {}:
        # what a signature file's first look set and this command left alone is not the
        # user's choice: the settings keep their value; a field changed here is the user's
        let mine = state.settings.plot.display
        if lfGain in p.look:
          if d.gain == was.gain: kept.gain = mine.gain else: p.look.excl lfGain
        if lfOverlap in p.look:
          if d.overlap == was.overlap: kept.overlap = mine.overlap else: p.look.excl lfOverlap
        if lfFills in p.look:
          if d.fills == was.fills: kept.fills = mine.fills else: p.look.excl lfFills
      let modelChanged = d.breakModel != was.breakModel
      if aux:
        state.change(cmd.origin, s):
          s.aux.display = carried(s.aux.display, state.settings.aux.display, kept)
      else:
        if state.inProject: kept.breakModel = state.settings.plot.display.breakModel
        state.change(cmd.origin, s):
          s.plot.display = carried(s.plot.display, state.settings.plot.display, kept)
      if modelChanged and state.inProject and not aux:
        # the project's model: kept in it, not in the user's settings
        state.change(coAgent, s): s.plot.display.breakModel = d.breakModel
        if keeps(cmd.origin) and not state.project.readOnly:
          state.project.doc.breakModel = d.breakModel
          state.project.doc.hasBreakModel = true
          state.projectChanged()
      # New limits (a wiggle mode's widest view, the margin of the overlap,
      # a turn): the view stays where it is, a wider one (from density, or
      # a turn to fewer pixels along the traces) narrowed keeping its first
      # trace, and one that showed the whole record shows the whole of it
      # again; the frontend follows.
      if p.laidOut and p.layout.traces > 0:
        let v = relimited(p.view, wasLimits, p.viewLimits(p.view.columns))
        if v != p.view:
          p.view = v
          inc p.jumps
      # Only a change of the samples reads again: the gain amount, a Fixed
      # amplitude and a type that is a scale alone change only the drawing.
      if d.onlyClipDiffers(was, p.kind):
        # a new clip percentile: the same samples, another level, made by
        # the reader from those it holds; the picture before stays meanwhile
        state.resample(k, relevel = true)
      elif not d.sameProcessing(was, p.kind):
        state.refetch(k, keepTiles = false)
      else:
        state.requestView(k) # a new view, or the extremes wiggles need
      state.settleGain(k, cmd.origin)
  of ckDisplayPreset: state.displayPreset(cmd)
  of ckNamePattern: state.namePattern(cmd)
  of ckOutputText: state.outputText(cmd)
  of ckOutputBinary: state.outputBinary(cmd)
  of ckReopen:
    if cmd.reopenPath.len == 0: state.ignore(cmd, "no file was named")
    elif state.sessions.anyIt(it.gathered and it.path == cmd.reopenPath):
      state.ignore(cmd, GatherNoReopen)
    elif cmd.origin == coAgent and cmd.openChoice.demuxDir.len > 0 and state.askPass == 0:
      state.ignore(cmd, AskingNotBuilt)
    else:
      let path = canonical(cmd.reopenPath)
      let kind = state.signatureKindOfPath(path)
      let c = cmd.openChoice
      if kind != sgNone and (c.standard != scDetect or c.verifyAll or c.twosComplement or
          c.access != acAuto or c.demuxDir.len > 0):
        state.ignore(cmd, "a vibrator signature file is decoded, not read as SEG-Y or SEG-D: " &
          "only its sample interval and its force channels (a .dat) or its time zero (a .vib) " &
          "can be chosen")
      elif kind == sgVib and c.signature.swapForces:
        state.ignore(cmd, "a .vib's channels are named by the file; choose the accelerometer " &
          "set in the Vibrator window")
      elif kind == sgDat and c.signature.fromFirstFrame:
        state.ignore(cmd, "t = 0 at the first frame is a .vib's option: a .dat's t = 0 is its " &
          "trigger")
      elif kind == sgNone and c.signature != SignatureChoice():
        state.ignore(cmd, "the sample interval, force-channel and time-zero options are for " &
          "vibrator signature files; this file is not one")
      elif c.signature.intervalUs != 0 and not (c.signature.intervalUs > 0 and
          c.signature.intervalUs < Inf):
        state.ignore(cmd, "the sample interval must be more than 0 us and finite")
      else:
        if cmd.reopenAll and kind != sgNone:
          state.sigChoices[sigIndex(kind)] = c.signature
          if not state.prepared.session.isNil:
            state.release(move state.prepared.session) # decoded as it was before
            state.prepared = (NoJob, nil)
        state.reopenWith(path, c, cmd.origin)
  of ckTheme:
    if cmd.theme.len > 64 or not cmd.theme.allCharsInSet({'a'..'z', 'A'..'Z', '0'..'9', '-', '_',
        ' ', '.'}) or ".." in cmd.theme:
      let shown = if cmd.theme.len > 40: runeSubStr(cmd.theme, 0, 40) & "..." else: cmd.theme
      state.ignore(cmd, "a theme is named by its file's name (`tokyo-night`), not `" &
        shown & "`")
    elif cmd.theme.len > 0 and state.themeNames.len > 0 and cmd.theme notin state.themeNames:
      state.ignore(cmd, "there is no theme `" & cmd.theme & "`; there are " &
        state.themeNames.join(", "))
    else:
      state.change(cmd.origin, s): s.theme = cmd.theme
  of ckNewProject: state.newProject(cmd)
  of ckOpenProject:
    if cmd.projectPath.len == 0: state.ignore(cmd, "no project was named")
    else: state.openProject(projectDirOf(canonical(cmd.projectPath)), cmd.origin)
  of ckListReferences:
    state.loadReferences(state.refsHome, main = false)
    if state.inProject and state.mainRefsHome.len > 0:
      state.loadReferences(state.mainRefsHome, main = true)
  of ckStoreReference: state.storeReference(cmd)
  of ckGenerateReference: state.generateReference(cmd)
  of ckPilotReference: state.pilotReference(cmd)
  of ckPilotPreview: state.pilotPreviewAsk(cmd)
  of ckSelectReference: state.selectReference(cmd)
  of ckDeleteReference: state.deleteReference(cmd)
  of ckRenameReference: state.renameReference(cmd)
  of ckCopyReference: state.copyReference(cmd)
  of ckViewReference: state.viewReference(cmd)
  of ckCloseRefView: state.closeRefView(cmd)
  of ckBackupDatabase: state.backupDatabase(cmd)
  of ckImportDatabase: state.importDatabase(cmd)
  of ckCloseProject:
    if not state.inProject: state.ignore(cmd, "no project is open")
    else:
      let name = state.project.doc.name
      state.leaveProject(restoreUser = true)
      state.change(cmd.origin, s): s.lastProject = ""
      state.log.add(sevInfo, "project", "Closed the project " & name & ".")
      state.vendor.choice = VendorChoice()
      state.reloadVendorMaps()
  of ckReloadVendors: state.reloadVendorMaps(loud = true)
  of ckVendorMap:
    if not state.inProject:
      state.ignore(cmd, "no project is open: outside a project the vendor maps are chosen " &
        "automatically")
    else: state.setVendorChoice(cmd.origin, parseChoice(cmd.vendorMap))
  of ckProjectFolder: state.projectFolder(cmd)
  of ckProjectCrs: state.projectCrs(cmd)
  of ckClearSurvey: state.clearSurvey(cmd)
  of ckUpdateSurvey:
    template p: untyped = state.project
    if not state.inProject: state.ignore(cmd, "no project is open")
    elif p.readOnly: state.ignore(cmd, "the project is open read-only (" & p.whyReadOnly & ")")
    elif p.survey == srKeeping:
      state.ignore(cmd, "the survey is being copied into the project: update it when it is")
    elif not p.originals.anyIt(it.state == osChanged):
      state.ignore(cmd, "no survey file of the project changed since it was copied in")
    else:
      if p.surveyJob != NoJob: discard state.jobs.cancel(p.surveyJob)
      p.offer = false
      p.survey = srKeeping
      p.surveyJob = state.jobs.submit(JobSpec(title: "Update the project's survey",
        lane: jlBackground, exclusive: @[p.dir.partOf(SurveyFolder)]), updateSurveyWork(p.dir,
        p.doc.survey, p.originals,
        state.inbox.poster))
      inc p.revision
  of ckHeader:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif not cmd.header.auto and cmd.header.fields.len == 0:
      state.ignore(cmd, "a display header needs at least one field")
    elif cmd.header.fields.anyIt(it.field == hfVendor and not usableLineName(it.name)):
      state.ignore(cmd, "a vendor field's name is 1 to 200 characters, with no control character")
    elif uniqueLines(cmd.header.fields).len > MaxHeaderLines:
      state.ignore(cmd, "a display header has at most " & $MaxHeaderLines & " lines")
    else:
      # each field once, as its menu gives
      let header = HeaderChoice(auto: cmd.header.auto, fields: uniqueLines(cmd.header.fields))
      state.panels[k].header = header
      if state.panels[k].role == prAux:
        state.change(cmd.origin, s): s.aux.header = header
      else:
        state.change(cmd.origin, s): s.plot.header = header
      state.refetch(k, keepTiles = true)
  of ckSort:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif state.panels[k].layers.len == 0: state.ignore(cmd, $cmd.panel & " shows nothing")
    elif cmd.order.len > MaxSortKeys:
      state.ignore(cmd, "a sort has at most " & $MaxSortKeys & " keys")
    elif cmd.order.anyIt(it.field == hfVendor and not usableLineName(it.name)):
      state.ignore(cmd, "a vendor field's name is 1 to 200 characters, with no control character")
    elif uniqueKeys(cmd.order) != state.panels[k].layers[0].order:
      let order = uniqueKeys(cmd.order) # each field once, as the sort dialog gives
      state.panels[k].layers[0].order = order
      state.change(cmd.origin, s):
        s.plot.order = order
        if order.len > 0 and presetOf(order, s.sortPresets) < 0:
          s.customOrder = order # the user's own keys, offered again
      state.reorder(k)
  of ckProcessing:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif state.panels[k].layers.len == 0: state.ignore(cmd, $cmd.panel & " shows nothing")
    else:
      template p: untyped = state.panels[k]
      let pr = cmd.processing.bounded # whoever sent it
      let was = p.layers[0].processing
      if pr != was:
        p.layers[0].processing = pr
        inc p.revision
        if state.inProject: # the project's filters: kept in it, not in the settings
          state.change(coAgent, s): s.plot.processing = remembered(pr)
          if keeps(cmd.origin) and not state.project.readOnly:
            state.project.doc.processing = remembered(pr)
            state.project.doc.hasProcessing = true
            state.projectChanged()
        else:
          state.change(cmd.origin, s): s.plot.processing = remembered(pr)
        if cmd.origin == coAgent: # the popover's warning for a width the record cannot resolve
          for n in pr.notches:
            if n.on and n notin was.notches:
              let words = narrowNotchWarning(n.widthHz, p.layout.samples, p.layout.dtMs)
              if words.len > 0: state.log.add(sevWarning, "filters", words)
        # Only another set of filters (or of the traces they take) reads
        # again, from the samples at hand: the plot from before stays until
        # the first new tile, which sets the level again (a filter changes
        # the amplitudes).
        let lay = p.layout
        if pr.filterPipeline(lay).stepsText != was.filterPipeline(lay).stepsText or
            (pr.aux != was.aux and pr.filtering):
          let first = p.requestGen != p.filterGen or p.filterRun == 0
          if first: p.filterRun = p.requestGen + 1 # the first of a run of filter changes
          # The first change keeps the read-ahead (one change, a click): the
          # next ones of a run (a slider dragged) ask for the view alone.
          state.resample(k, relevel = true, readAhead = first)
          p.filterGen = p.requestGen
  of ckEdit, ckReverseAll, ckUndoEdit, ckRedoEdit, ckClearEdits, ckOwnFilter, ckTimeShift:
    # Reversing every trace is an edit of the file, so not a setting: kept with it.
    state.editTraces(cmd)
  of ckExportEdits: state.exportEdits(cmd)
  of ckImportEdits: state.importEdits(cmd)
  of ckFileMemory: state.listMemory()
  of ckForgetFiles: state.forgetFiles(cmd)
  of ckHover:
    # The UI sends a hover on every move, so one on a trace of a file closed
    # in the same frame is no mistake the user could act on: it clears the
    # hover, and says nothing.
    # The map lights up where it was recorded.
    let known = cmd.trace >= 0 and state.findTrace(cmd.trace) >= 0
    let trace = if known: cmd.trace else: -1
    if trace != state.selection.hover:
      discard state.selection.setHover(trace, state.pointsOfTrace(trace))
  of ckSelect:
    var known: seq[int]
    var asked = cmd.traces
    if cmd.all:
      let k = state.findPanel(MainPanel)
      let i = if k >= 0: state.shownFile(k) else: -1
      asked = if i >= 0: state.panels[k].allShown(state.sessions[i].base) else: @[]
    for t in asked:
      if state.findTrace(t) >= 0: known.add t
    if known.len < asked.len:
      state.ignore(cmd, plural(asked.len - known.len, "trace") & " of " &
        $asked.len & " are in no open file")
    if known.len > 0 or cmd.mode == smReplace:
      state.selection.select(known, cmd.mode)
  of ckClearSelection:
    state.selection.clear()
  of ckLoadSurvey:
    if cmd.paths.len == 0: state.ignore(cmd, "no file was named")
    for given in cmd.paths:
      if given.len == 0: state.ignore(cmd, "a file name was empty")
      else: state.loadSurvey(canonical(given))
  of ckMapView:
    state.followMap()
    state.map.setView(keptMap(cmd.mapView, state.map.limits), cmd.mapRemember)
  of ckMapBack:
    discard state.map.goBack()
  of ckMapLayer:
    if cmd.mapScale != 0 and not validScale(cmd.mapScale):
      state.ignore(cmd, "a layer's size scale is from " & $MinLayerScale & " to " &
        $MaxLayerScale)
    else:
      state.map.show(cmd.mapLayer, cmd.shown)
      if cmd.mapScale != 0: state.map.setScale(cmd.mapLayer, cmd.mapScale)
  of ckSelectPoints:
    # A range: the points along the line from the one clicked last.
    let anchor = state.selection.pointAnchor
    let points = if cmd.pointMode != smRange or cmd.points.len == 0: cmd.points
                 elif state.survey.find(anchor.layer) < 0: @[cmd.points[0]]
                 else: state.survey.lineRange(anchor, cmd.points[0])
    # A point of a shot log chooses the rows of its shot, all of them (a shot taken twice has
    # two), and the traces of the file shown that belong to them, in the mode the others are
    # selected in; the points of other layers are selected as ever.
    var plain: seq[PointRef]
    var shotLogId = -1
    var shotRows: seq[int]
    for p in points:
      let li = state.survey.find(p.layer)
      if li >= 0 and state.survey.layers[li].origin == loShotLog and
          (shotLogId < 0 or shotLogId == state.survey.layers[li].shotLog):
        shotLogId = state.survey.layers[li].shotLog
        for row in state.survey.layers[li].rowsAtPoint(p.point, state.follow.indexOf(shotLogId)):
          if row notin shotRows: shotRows.add row
      else: plain.add p
    var traces: seq[int]
    if plain.len > 0 or shotLogId < 0:
      traces = state.survey.tracesAt(plain)
      case cmd.pointMode
      of smReplace, smRange: # the points' own traces replace those selected
        # (the traces first: a replace of them takes the points out too; the
        # points once, not kept and selected again: half a million of them
        # took a frame each time)
        state.selection.select(traces, smReplace)
        state.selection.selectPoints(plain, smReplace)
      of smAdd, smRemove:
        state.selection.selectPoints(plain, cmd.pointMode)
        state.selection.select(traces, cmd.pointMode)
      of smToggle:
        state.selection.selectPoints(plain, cmd.pointMode)
        let added = plain.len > 0 and plain[0].key in state.selection.pointKeys
        state.selection.select(traces, if added: smAdd else: smRemove)
    if shotLogId >= 0:
      state.selectShotRows(shotLogId, shotRows, traces = true, mode = cmd.pointMode,
        others = plain.len > 0)
    # a range starts where the one before did
    if cmd.pointMode == smRange and state.survey.find(anchor.layer) >= 0:
      state.selection.pointAnchor = anchor
    if cmd.jump and traces.len > 0 and shotLogId < 0: state.showPoints(cmd)
    if cmd.zoomMap and cmd.points.len > 0 and state.map.view.isSet:
      state.followMap()
      let v = stationView(state.survey, cmd.points, state.map.view, state.map.limits)
      if v != state.map.view:
        state.map.setView(v, true)
        inc state.map.jumps
  of ckSelectShotRows:
    if state.findShotLog(cmd.shotLogId) < 0:
      state.ignore(cmd, "no shot log has the id " & $cmd.shotLogId)
    else: state.selectShotRows(cmd.shotLogId, cmd.shotRows, cmd.shotTraces)
  of ckHoverPoints:
    # Every move over the map: the plot draws their traces as it draws its
    # own hover. A point of a layer gone in the same frame is passed by.
    if cmd.points != state.selection.hoverPoints:
      var points: seq[PointRef]
      var traces: IntSet
      for p in cmd.points:
        if state.survey.find(p.layer) >= 0:
          points.add p
          for t in state.survey.tracesAt(p): traces.incl t
      state.selection.setHoverPoints(points, traces)
  of ckShowPoints:
    state.showPoints(cmd)
  of ckJoin:
    var i = state.findSession(cmd.joinFile)
    var blocked = false
    if i >= 0 and state.sessions[i].derived:
      let origin = state.sessions[i].diskPath
      i = -1
      for j, s in state.sessions:
        if not s.derived and s.diskPath == origin: i = j
      if i < 0:
        state.ignore(cmd, "the file on disk is not open")
        blocked = true
    if blocked: discard
    elif i < 0 and cmd.joinFile != NoSession:
      state.ignore(cmd, $cmd.joinFile & " is not open")
    elif state.importing:
      state.ignore(cmd, "a survey import is under way: one at a time")
    elif cmd.joinFiles.len == 0: state.ignore(cmd, "no survey file was named")
    else: state.startJoin(i, cmd)
  of ckSelectUnmatched:
    state.selectUnmatched(cmd)
  of ckChooseUnit:
    if cmd.unitChoice.survey.len == 0 and cmd.unitChoice.file.len == 0:
      state.ignore(cmd, "it names no survey file and no seismic file")
    else: state.unitChoices.choose(cmd.unitChoice)
  of ckChooseCrs: state.chooseCrs(cmd)
  of ckSurveyUnits:
    for f in cmd.unitsOf:
      if f.path.len == 0: state.ignore(cmd, "a file name was empty")
      elif state.surveyHead(f.path) < 0 or state.heads[state.surveyHead(f.path)].problem.len > 0:
        # A short job each, on a lane of their own: one file on a drive that
        # does not answer holds the lane until it is said not to answer
        # (`StallAfter`), and nothing else.
        let job = state.jobs.submit(JobSpec(title: "Read the units of " &
          f.path.extractFilename, lane: jlPeeks, reads: @[f.path]),
          surveyHeadWork(f, state.inbox.poster))
        let i = state.surveyHead(f.path)
        if i >= 0: state.heads[i] = SurveyHead(file: f)
        else: state.heads.add SurveyHead(file: f)
        state.headJobs.add (job, f.path)
  of ckPrepare:
    state.prepareWanted = if cmd.path.len > 0: canonical(cmd.path) else: ""
    state.prepareNext()
  of ckOpenPair: state.openPair(cmd)
  of ckRetry:
    if cmd.panel == NoPanel: state.retryListing()
    else:
      let k = state.findPanel(cmd.panel)
      if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
      else:
        state.retry(k)
        state.retryDerived()
  of ckStopReading:
    let k = state.findPanel(cmd.panel)
    if k < 0: state.ignore(cmd, $cmd.panel & " does not exist")
    elif not state.readers[k].isNil:
      # Its late tiles answer an old request and are dropped; nothing is read
      # until Retry, another gather or another file.
      let name = state.windowTitle(cmd.panel)
      state.readers[k].abandon()
      inc state.panels[k].requestGen
      state.panels[k].pending = ReadRequest()
      inc state.panels[k].revision
      let i = state.shownFile(k)
      let file = if i >= 0: state.sessions[i].name else: "the file"
      state.unread.keepItIf(it.panel != cmd.panel)
      state.unread.add (cmd.panel, ucStopped, "Not reading " & file & ": the plot stopped " &
        "waiting for its drive, and shows what it had read.")
      state.log.add(sevInfo, "files", "The " & name & " window stopped waiting for the drive " &
        "of " & file & ": it shows what it had read. Retry reads again.")
  of ckInspect:
    if cmd.table.fields.len > MaxTableColumns:
      state.ignore(cmd, $cmd.table.fields.len & " columns asked: a table shows " &
        $MaxTableColumns & " at most")
    else:
      state.inspect.parts = cmd.inspect # read for by `followInspect`, after every command
      state.inspect.table = cmd.table
      # The rows asked for: an int32 at most, and at most MaxTableRows of them.
      template rows: untyped = state.inspect.table.rows
      rows.a = clamp(rows.a, 0, int(int32.high))
      rows.b = clamp(rows.b, 0, int(int32.high))
      rows.b = min(rows.b, rows.a + MaxTableRows - 1)
  of ckSpectrum: state.openSpectrum(cmd)
  of ckSpectrumDisplay: state.showSpectrum(cmd)
  of ckCloseSpectrum: state.closeSpectrum(cmd)
  of ckSpectrumCursor: state.holdCursor(cmd)
  of ckStepTrace: state.stepTrace(cmd)
  of ckOpenPlot: state.openPlot(cmd)
  of ckPlotDisplay: state.showPlot(cmd)
  of ckPlotCursor: state.holdPlotCursor(cmd)
  of ckClosePlot: state.closePlot(cmd)
  of ckAuxWindow:
    if cmd.onScreen != state.auxOpen:
      state.auxOpen = cmd.onScreen
      if state.auxOpen and state.auxIndex < 0: discard state.addPanel(prAux)
      state.followAux()
  of ckSpectrumPanel:
    template live: untyped = state.spectra[0]
    if cmd.onScreen != live.shown:
      live.shown = cmd.onScreen
      inc live.revision
      if not live.shown:
        # Hidden: nothing more is asked, and the work under way is dropped.
        if not state.spectrumReader.isNil: state.spectrumReader.cancel(LiveSpectrum)
        live.waiting = false
        state.liveKey = LiveKey(session: NoSession)
        if state.spectra.len == 1: state.spectrumReader.forget() # no window needs them
    if cmd.onScreen and cmd.origin == coAgent: inc live.front # the window brought forward
  of ckUnloadSurvey:
    let i = state.survey.find(cmd.layer)
    if i < 0: state.ignore(cmd, $cmd.layer & " is not loaded")
    elif state.survey.layers[i].origin != loSurveyFile:
      state.ignore(cmd, $cmd.layer & " holds an open file's positions: they go when it is closed")
    else:
      let name = state.survey.layers[i].name
      let wasKey = state.checkKey
      discard state.survey.remove(cmd.layer)
      state.pruneDerived()
      state.log.add(sevInfo, name, name & " was taken out of the survey.")
      if state.checkKey != wasKey: # the records were checked against it
        for s in state.sessions:
          if state.joinedRelations(s.id) < 0: state.checkRecords(s)
  of ckSetCompare: state.setCompare(cmd)
  of ckClearCompare: state.clearCompare(cmd)
  of ckSwapCompare: state.swapCompare()
  of ckCompareDisplay: state.showCompare(cmd)
  of ckCompareWindow: state.setCompareWindow(cmd)
  of ckCorrelate: state.setCorrelate(cmd)
  of ckReceiverGather: state.startReceiverGather(cmd)
  of ckSubfolders: state.setSubfolders(cmd)
  of ckTreatAs: state.treatAs(cmd)
  of ckFileAuxMark: state.fileAuxMark(cmd)
  of ckProjectAuxMark: state.projectAuxMark(cmd)
  of ckStationMove: state.stationMove(cmd)
  of ckTraceRule: state.traceRuleCommand(cmd)
  of ckSensor: state.sensorCommand(cmd)
  of ckOwnPosition: state.askOwnPosition(cmd)
  of ckVibProfile: state.storeVibProfile(cmd.origin, cmd.vibProfile)
  of ckVibWeights: state.storeVibWeights(cmd.origin, cmd.vibWeights)
  of ckQcLimits: state.storeQcLimits(cmd)
  of ckImportShotLog: state.importShotLogCmd(cmd)
  of ckRemoveShotLog: state.removeShotLogCmd(cmd)
  of ckClearShotLog: state.clearShotLogCmd(cmd)
  of ckRemapShotLog: state.remapShotLogCmd(cmd)
  of ckEditShotCell: state.editShotCellCmd(cmd)
  of ckUndoShotEdit: state.undoShotEditCmd(cmd)
  of ckRedoShotEdit: state.redoShotEditCmd(cmd)
  of ckShotLayout: state.shotLayoutCmd(cmd)
  of ckAddLeap:
    let date = LeapDate(year: cmd.leapYear, month: cmd.leapMonth, day: 1)
    try:
      var next = currentLeapTable().withLeap(date, cmd.leapStep)
      if (date.year, date.month, date.day) >
          (next.checkedTo.year, next.checkedTo.month, next.checkedTo.day):
        next.checkedTo = date
      state.adoptLeap(next, addedSentence(date, next.entries[^1].gpsMinusUtc))
    except ValueError as e:
      state.ignore(cmd, e.msg)
  of ckRemoveLeap:
    let why = removeLeapProblem()
    if why.len > 0: state.ignore(cmd, why)
    else:
      var next = currentLeapTable()
      let last = next.entries[^1]
      let date = LeapDate(year: last.year, month: last.month, day: last.day)
      next.entries.setLen(next.entries.len - 1)
      state.adoptLeap(next, removedSentence(date))
  of ckReloadLeaps: state.reloadLeaps()
  of ckResetLeaps:
    let shipped = defaultLeapTable()
    state.adoptLeap(shipped, resetSentence(shipped.checkedTo))
  of ckCutGather: state.cutGatherCmd(cmd)
  of ckExportShotSps: state.exportShotSpsCmd(cmd)
  of ckUnderlay: state.underlayCommand(cmd)
  of ckWindows:
    var trial = state.windows
    let nameWhy = if cmd.window == widSlice and cmd.windowPatch.slice.name.isSome:
        sliceNameProblem(cmd.windowPatch.slice.name.get)
      elif cmd.window == widMap: state.windows.mapLayersProblem(cmd.windowPatch.map)
      else: ""
    if nameWhy.len > 0: state.ignore(cmd, nameWhy)
    else: trial.apply(cmd.window, cmd.windowPatch)
    if nameWhy.len == 0 and trial != state.windows:
      # the Output window's, the Slice dialog's and a map layer's choices are the
      # project's: with none open they last the session
      let storing = stores(cmd.origin, knKeep, state.agentLevel) and
        (cmd.window notin {widOutput, widSlice, widMap} or state.project.dir.len > 0)
      state.windows.apply(cmd.window, cmd.windowPatch)
      inc state.windowsRev
      if storing:
        let keptBefore = state.keptWindows
        state.keptWindows.apply(cmd.window, cmd.windowPatch)
        if state.keptWindows != keptBefore:
          inc state.layoutRev
          state.layoutAt = getMonoTime()
      elif cmd.origin != coWindow:
        state.notKept = true
      if state.project.dir.len > 0 and state.project.readOnly:
        state.log.add(sevInfo, "layouts", "Window settings are kept for this " &
          "session: the project is read-only.")
    if nameWhy.len == 0 and cmd.window == widMap:
      state.adoptLoadedMap(resetMissing = true)
      state.agreePatchedMap(cmd.windowPatch.map)
  of ckAgentLevel:
    if not keeps(cmd.origin):
      state.ignore(cmd, "The user does this in the window.")
    else:
      if cmd.agentLevel < alChange: state.dropHeld(roles = true)
      state.agentLevel = cmd.agentLevel
      state.change(cmd.origin, s): s.agent.level = cmd.agentLevel

proc takeLayout(state: var AppState; m: Msg) =
  ## A layout the disk thread read: shown, and with `rpImportLayout` kept
  ## among the user's layouts under its name.
  let file = m.readPath.extractFilename
  if m.readError.len > 0:
    state.log.add(sevError, "layouts", "Cannot load the layout in " & m.readPath & ": " &
      m.readError & ".")
    return
  var problems: seq[string]
  var l: Layout
  try:
    # The disk thread read the NIF tree: only taking it in is left here.
    if m.docError.len > 0: raise newException(NifError, m.docError)
    l = readLayout(m.doc, file, problems)
  except NifError as e:
    state.log.add(sevError, "layouts", "Cannot load the layout: " & e.msg & ".")
    return
  state.logProblems("layouts", problems)
  if l.name.len == 0 or layoutNameProblem(l.name).len > 0: l.name = m.readPath.splitFile.name
  if layoutNameProblem(l.name).len > 0: l.name = "Imported"
  state.loaded = l
  inc state.loads
  let bookBefore = state.keptWindows
  state.takeWindows(l.windows)
  if state.keptWindows != bookBefore:
    inc state.layoutRev
    state.layoutAt = getMonoTime()
  state.log.add(sevInfo, "layouts", "Layout \"" & l.name & "\" loaded.")
  if m.purpose == rpImportLayout and state.configDir.len > 0:
    var name = l.name
    var n = 2
    while state.layoutList.anyIt(not it.preset and it.name.toLowerAscii == name.toLowerAscii):
      name = l.name & " " & $n
      inc n
    state.saveNamed(name, l.imgui)

proc takeIn(state: var AppState; m: Msg) =
  ## A document the disk thread read: settings to import, a layout to load.
  let name = m.readPath.extractFilename
  case m.purpose
  of rpLayouts:
    # Listed before the layouts saved since were written: they are kept.
    state.layoutList = m.layouts
    for l in state.savedLayouts: state.layoutList = state.layoutList.added(l)
  of rpLoadLayout, rpImportLayout: state.takeLayout(m)
  of rpImportSettings:
    var by = coWindow # the disk thread answers in the order it was asked
    if state.importsBy.len > 0:
      by = state.importsBy[0]
      state.importsBy.delete 0
    if m.readError.len > 0:
      state.log.add(sevError, "settings", "Cannot import the settings in " & m.readPath &
        ": " & m.readError & ".")
    else:
      var problems: seq[string]
      try:
        if m.docError.len > 0: raise newException(NifError, m.docError)
        state.change(by, s): # read over each, as over the settings in effect before
          problems.setLen 0
          s = cleaned(readSettings(m.doc, name, s, problems))[0]
        state.logProblems("settings", problems)
        state.log.add(sevInfo, "settings", "Settings imported from " & m.readPath &
          (if problems.len > 0: ", except what is said above." else: "."))
      except NifError as e:
        state.log.add(sevError, "settings", "Cannot import the settings: " & e.msg &
          ". Nothing was changed.")
  of rpLeapFile:
    if m.readError.len > 0:
      state.log.add(sevWarning, "leap seconds", "Cannot read " & m.readPath & ": " &
        m.readError & ". The table in use is unchanged.")
    else:
      let parsed = parseLeapTable(m.content)
      let chosen = chooseLeap(parsed.table, parsed.problems, m.readPath)
      for n in chosen.notes: state.log.add(n.severity, "leap seconds", n.text)
      if chosen.notes.len == 0:
        state.adoptLeap(chosen.table, "Read " & m.readPath.extractFilename & " again: " &
          $chosen.table.entries.len & " leap seconds, known complete through " &
          dateText(chosen.table.checkedTo) & ".")
      else:
        state.adoptLeap(chosen.table, "", save = false)

proc drainInbox*(state: var AppState): bool =
  ## Takes in what the workers posted and how the jobs ended, in that order
  ## per job. Call it once per frame; it never waits. True when anything
  ## came in.
  assertUiThread()
  # A job that does not answer: its lane goes on without it, a cancelled one is left.
  state.jobs.tend()
  var k = 0 # a reader of the Headers window left in a drive: gone once it has ended
  while k < state.leftInspectors.len:
    if state.leftInspectors[k].hasEnded: state.leftInspectors.delete(k)
    else: inc k
  k = 0
  while k < state.leftSpectrumReaders.len:
    if state.leftSpectrumReaders[k].hasEnded: state.leftSpectrumReaders.delete(k)
    else: inc k
  # Finished jobs first: a job posts before it finishes, so every message of
  # a job seen finishing here is in the mail drained next.
  let finished = state.jobs.takeFinished()
  state.inbox.drainInto(state.mail)
  if state.heldMail.len > 0: # (taken while records were handed over: they came first)
    var all = move state.heldMail
    for m in state.mail.mitems: all.add move m
    state.mail = move all
  result = finished.len > 0 or state.mail.len > 0
  state.refreshPilotViews()
  state.keepEffective()
  for m in state.mail.mitems:
    case m.kind
    of mkOpened:
      if m.job == state.preparing.job: state.takePrepared(move m.session, m.job)
      else: state.adopt(move m.session, m.job)
    of mkLog:
      if m.entry.source == ImportSwapped or m.entry.source == ImportReopen or
          m.entry.source == ImportIdle or m.entry.source == ImportCloseLeft or
          m.entry.source == ImportCloseLater:
        state.finishImport(move m.entry)
      elif m.entry.source == "folder-copy":
        state.takeFolderCopy(m.entry.text)
      else:
        let backed = m.entry.text.startsWith("Backed up the records database")
        state.log.add(move m.entry)
        if backed: state.askFolderCopy()
    of mkGathered: state.takeGathered(move m)
    of mkRead: state.takeIn(m)
    of mkListed: state.takeListed(move m)
    of mkWatched: state.takeWatched(move m)
    of mkKinds: state.takeKinds(move m)
    of mkVendorFields: state.takeVendorFields(move m)
    of mkPaired: state.takePaired(move m)
    of mkSurvey:
      let madePath = m.layer.path
      state.takeSurvey(move m.layer, m.job)
      if state.autoAwaits.len > 0 and madePath == state.autoAwaits:
        state.autoAwaits = ""
        let sources = move state.autoFor
        state.autoFor = @[]
        if state.survey.findFile(madePath) >= 0:
          state.keepMadeO(madePath, sources)
          let made = state.survey.findFile(madePath)
          if made >= 0: state.submitSurveyFill(state.survey.layers[made].relations)
    of mkChecked: state.takeChecked(move m)
    of mkJoining: state.takeJoinPlan(move m)
    of mkJoined: state.takeJoined(m)
    of mkMoves: state.takeMoves(m)
    of mkLeap: state.takeLeap(m)
    of mkInspected: state.takeInspected(move m)
    of mkSpectrum: state.takeSpectrum(move m)
    of mkAnalysis: state.takeAnalysis(move m)
    of mkSurveyHead:
      let i = state.surveyHead(m.surveyHead.file.path)
      if i >= 0: state.heads[i] = move m.surveyHead
    of mkCrsCatalog:
      if m.job == state.catalogJob:
        if m.catalogProblem.len > 0:
          state.catalog = CrsCatalog(status: catUnavailable, reason: m.catalogProblem,
            retry: m.catalogRetry)
        else:
          state.catalog = CrsCatalog(status: catReady, rows: move m.catalogRows)
    of mkCrsChecked: state.takeCrs(m)
    of mkUnderlayOpened, mkUnderlayFailed: state.takeUnderlay(m)
    of mkProject: state.takeProject(move m)
    of mkVendor: state.takeVendor(move m)
    of mkTreated: state.takeTreated(move m)
    of mkReferences: state.takeReferences(move m)
    of mkCompare: state.takeCompare(move m)
    of mkComparePicture: state.takeComparePicture(move m)
    of mkSpreads: state.takeSpreads(move m)
    of mkDerived: state.takeDerived(move m)
    of mkShots: state.takeShots(move m)
    of mkRecordQc: state.takeRecordQc(move m)
    of mkFirstBreaks: state.takeFirstBreaks(move m)
    of mkIdentified: state.takeIdentified(move m)
    of mkHashed: state.takeHashed(move m)
    of mkMemoryList: state.takeMemoryList(move m)
    of mkMemoryLooked: state.takeLooked(move m)
    of mkSaved: state.takeSaved(m)
    of mkRecordsState, mkRecordsLookedUp, mkRecordsWritten, mkRecordsChanged, mkRecordsPage,
        mkRecordsPlan, mkRecordsDone:
      state.takeRecords(move m)
    of mkEditsList: state.takeEditsList(move m)
    of mkEditsRead: state.takeImported(move m)
    of mkLayout:
      let k = state.findPanel(m.panel)
      if k >= 0 and m.sourceGen == state.panels[k].sourceGen:
        template p: untyped = state.panels[k]
        p.layout = m.layout
        p.laidOut = true
        p.known = m.known
        p.widest = m.widest
        p.componentCodes = m.components
        p.componentCounts = m.componentCounts
        p.componentSensors = m.componentSensors
        if m.componentsCleared and p.layers.len > 0:
          p.layers[0].filter.components = {}
        # The next gather at the scales of the one before; a first one fits
        # (in a wiggle mode, as far as its limit, from the first trace).
        p.view = if p.carry.traces.width > 0:
            carried(Viewport(traces: p.carry.traces, timeMs: p.carry.timeMs,
              columns: p.view.columns, rows: p.view.rows),
              p.viewLimits(p.carryLayout, p.view.columns), p.viewLimits(p.view.columns))
          else: fitted(p.viewLimits(p.view.columns), p.view.columns, p.view.rows)
        p.carry = Viewport()
        inc p.jumps
        inc p.revision
        state.requestView(k)
    of mkOrder:
      let k = state.findPanel(m.orderPanel)
      if k >= 0 and m.orderGen == max(state.panels[k].sourceGen, state.panels[k].orderGen):
        state.panels[k].shown = move m.positions
        inc state.panels[k].revision
    of mkUnread:
      let k = state.findPanel(m.unreadPanel)
      if k >= 0 and m.unreadGen == state.panels[k].sourceGen:
        state.unread.keepItIf(it.panel != m.unreadPanel)
        state.unread.add (m.unreadPanel, m.cause, m.why)
        inc state.panels[k].revision
    of mkTraceRead:
      state.traceReads.add (m.job, m.readKeys, move m.headerRows, move m.readVendor)
      if state.traceReads.len > MaxTraceReads: state.traceReads.delete(0) # never taken
    of mkOwnPosition:
      state.ownAsking.keepItIf(it.session != m.ownSession or it.index != m.ownIndex)
      state.ownPositions.keepItIf(it.session != m.ownSession or it.index != m.ownIndex)
      state.ownPositions.add (m.ownSession, m.ownIndex, m.ownKeys, m.ownWhy)
      if state.ownPositions.len > MaxOwnPositions: state.ownPositions.delete(0)
    of mkTile:
      let k = state.findPanel(m.tile.panel)
      # The newest request's tile; or, while the filters change frame after
      # frame with nothing else between (a slider dragged), one asked for
      # since they began, newer than those held: the plot follows the
      # slider rather than wait for it to stop.
      let following = k >= 0 and state.panels[k].filterRun > 0 and
        state.panels[k].requestGen == state.panels[k].filterGen and
        m.tile.request.gen >= state.panels[k].filterRun and
        m.tile.request.gen < state.panels[k].requestGen and
        state.tiles[k].allIt(it.request.gen < m.tile.request.gen)
      if k >= 0 and m.tile.levelOnly:
        # the record's level, from its reader, for the changes since it was asked for
        template p: untyped = state.panels[k]
        if p.relevel and m.tile.request.gen >= p.levelSince:
          if not m.tile.request.isEmpty: p.level = m.tile.level # (else none could be had)
          p.relevel = false
          inc p.revision
          state.settleGain(k, coWindow)
      elif k >= 0 and (m.tile.request.gen == state.panels[k].requestGen or following):
        state.unread.keepItIf(it.panel != m.tile.panel) # read again
        state.timeRead(m.tile)
        m.tile.id = state.nextTile
        inc state.nextTile
        # The record's level: a tile of its basis gives it (one of
        # filters already replaced for now, and the newest request's again:
        # the level the plot keeps is of the filters it ends with); a tile
        # of a part of it stands in only while there is none.
        let whole = m.tile.request.sameReach(state.panels[k].basis)
        if state.panels[k].level.clip.isNaN or (state.panels[k].relevel and whole):
          state.panels[k].level = m.tile.level
          if whole and not following: state.panels[k].relevel = false
        # The first tile in a new order, or after the samples changed,
        # replaces every tile from before.
        let since = if following: m.tile.request.gen
                    else: max(state.panels[k].orderGen, state.panels[k].samplesGen)
        state.tiles[k].keepItIf(it.request.gen >= since)
        if m.tile.request.gen == state.panels[k].requestGen and m.tile.windowed > 0:
          state.panels[k].around.flat = m.tile.windowless # (the reader found them flat)
        state.tiles[k].add move m.tile
        if state.tiles[k].len > MaxTiles: state.tiles[k].delete(0)
        var values = 0
        for t in state.tiles[k]: values += t.data.len + t.envelope.len
        while state.tiles[k].len > 1 and values > MaxPanelValues: # the oldest go first
          values -= state.tiles[k][0].data.len + state.tiles[k][0].envelope.len
          state.tiles[k].delete(0)
        inc state.panels[k].revision
        state.settleGain(k, coWindow) # the data's own: kept when the user's Fixed waits for it
        # The view may have moved on while the tile was read: the read-ahead
        # is filled again around it now.
        state.requestView(k)
  state.mail.setLen 0
  for job in finished:
    state.onFinished(job)
    state.releaseSurvey(job)
  if state.batchSurvey.left.len > 0:
    state.batchSurvey.left.keepItIf(state.jobs.workingOn(it.job))
  if state.batchSurvey.pinsLeft.len > 0:
    state.batchSurvey.pinsLeft.keepItIf(state.jobs.workingOn(it.job))
  if not state.batchSurvey.joined.isNil and
      not state.survey.surveyFilesAre(state.batchSurvey.joinedFrom):
    state.batchSurvey.joined = nil # a survey file came or went (a job that reads it holds it)
  if state.leftChecks.len > 0: state.leftChecks.keepItIf(state.jobs.workingOn(it.job))
  state.prepareNext() # (once the main panel has its tile; or a prepare ended)
  if state.stoppedWaiting: state.followNewest() # (a stopped .dat's time may be up)
  state.followMap() # a layer came, or went with a file
  state.relink()
  state.followHidden()
  state.followAux()
  state.followInspect()
  let followed = state.filesHeldByFollow()
  state.followSpectrum()
  state.followPlots()
  state.releaseFollowed(followed)
  state.followMapWork()
  state.followMemoryLook()
  state.followLookups()
  state.storeEdits() # (the edits the last frame's commands made, one write a content)
  state.followProject()
  state.noteScales()
  state.followMoves()
  state.followLeap()
  state.noteUnderlayStalls()
