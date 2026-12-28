## The boundary around the program's state, checked from source text alone (nothing of the
## program is compiled). `core/state.nim` holds `AppState`; a feature's data and logic live in
## its module under `core/app/`; `core/appstate.nim`, `core/reads/` and `core/flows/` are the
## places the rest of `state.nim` may go to. The rules, each with its list here:
## Putting either survey preview request helper back in appstate fails the declaration check.
## With the old FlowLong entry, the measured 147 lines of showPlot disagree with 148.
## - `OwnerOf` names every loose field of `AppState` (one whose type is not declared under
##   `core/app/`) with the group of fields it belongs to. A new field has a type from
##   `core/app/`. A listed field that is gone, or has such a type now, fails too: the list
##   only shrinks. A field list the scan cannot read (a `when` or `case`, or a line with no
##   `:`) is refused, rather than skip the fields in it.
## - `OpenFields` names the exported fields of the object types under `core/app/` and in
##   `core/appstate.nim`, and only shrinks.
## - `privateAccess` is used only in `core/state.nim`, `core/reads/` and `core/flows/`; no
##   file under `src/` imports `core/state` or `core/appstate` with `{.all.}`; the one
##   `include` under `core/` is in `AllowedIncludes`.
## - Imports point down: no module of `core/app/`, `core/appstate.nim`, `core/reads/` or
##   `core/flows/` imports `ui/`, `remote/` or `core/state`; `core/app/` imports neither
##   `appstate`, reads, flows nor another `core/app` module; `appstate` no reads or flows;
##   reads no other read and no flows; a flow no other flow. `AllowedImports` names the
##   pairs let through. No file under `ui/`, `remote/` or `view/` imports `core/appstate`
##   or a module of `core/reads/` or `core/flows/`, and `core/state` passes on `appstate`'s
##   names, and a read or flow module's, by a list of them, never by `export appstate`,
##   `export reads/<x>` or `export flows/<x>` (whole or with `except`, or by the name its
##   import gives it, alias or own), which would export the module too.
## - An `export <module> except` leaves the excluded names reachable with the module prefix.
##   KnownQualifiedExports lists the seven existing exceptions allowed through core/state.
## - Catches a `WriterCalls` call, an assignment to `state` and a `ChangeCalls` call. A `var`
##   parameter a routine fills is the caller's, and the routine is a read only when every
##   caller passes a local: a routine of `core/reads/` with a `var` parameter (a wrapped
##   signature too; only the text inside the parameter parentheses, so a `var` return type
##   is not one) must be named in `VarReads` with that reason (D555), and a line whose
##   routine is gone fails. A name in backticks is the text between them. A tripwire beside
##   reading each body, not a proof. It cannot see the callers of an out-parameter (the list
##   is made by hand from them), a
##   write made by a callee, an alias, a state parameter under another name, a one-line proc,
##   or a writer called without parentheses (`x.holdRef y`).
## - No file under `core/reads/` or `core/flows/` is over `MaxFileLines` lines.
## - With the old length after the CMP check left the frame loop, `drainInbox` was one line shorter.
## - `LongRoutines` names every routine of `core/state.nim` of `MaxLines` lines or more, with
##   its exact length. `IncludedLong` names the same for every file that `include` pulls into
##   `state.nim`, with the file, and `FlowLong` for every module of `core/flows/`. One that
##   is new, longer, shorter or gone fails, so a change in length shows in the diff.
## The 296-line allowance failed after the idle drawing command added a line.
##
## A routine is a line that starts with `proc`, `func`, `template`, `iterator`, `method`,
## `converter` or `macro`, in column 0, or further in only because it stands under a
## top-level `when` (or an `else` or `elif` of one, a `when` nested there included). One
## nested inside another routine is not listed, nor a `proc` that is only the text of a
## `when` condition before its colon. Its length counts from that line to the last line
## indented further, before the next code at the same indent or less: the signature, doc
## comment, body and the blank lines inside it, not the blank lines or comments at its
## indent after it. Each file is counted on its own. An `include` is resolved beside the
## including file (`.nim` added when the name has none), the compiler's first look, and
## followed recursively, a `when`/`if`/`elif`/`else` on the same line included: both
## branches. A file the scan cannot place fails the test, so its routines cannot hide.
##
## Seen to fail: each check of the rules, removed alone, failed its block, on the sources or
## on the made-up text of the self-tests below. Dropping the read of a routine under a
## top-level `when` left `underWhen` unmeasured (`routineUnderWhenIsMeasured`). Counting only
## past `MaxLines` left a routine of exactly `MaxLines` unlisted (`exact`). Counting the name
## of an exported object type as one of its fields listed `Sealed`'s, whose fields are all
## private (`openFieldCheckerCatchesViolations`). Taking only `privateAccess(AppState)` as a
## use let a `privateAccess` of another type name `core/appstate` exports through
## (`accessCheckerCatchesViolations`). Leaving `core/appstate.nim` out of the open-field
## scan listed none of its fields (`openFieldsAreListed`). A `*` on a field of `Pending`
## is a new exported field (`openFieldCheckerCatchesViolations`). Dropping the check that
## a file under `ui/`, `remote/` or `view/` imports `core/appstate` let that import
## through (`importCheckerCatchesViolations`). The old sentence that every type is exported
## by name only, fields private, failed `aggregateDocsSayWhatIsTrue`. Dropping the check that
## `core/state` exports the module `appstate` let `export appstate except` through
## (`exportCheckerCatchesViolations`). Dropping the same check for a read module let
## `export reads/settings` and `export readSettings except` through. With the read modules
## as the first move left them (seven writers and three that call or step one), the
## write rule named each call (`readsWriteNothing`). With `import ../core/reads/files` added
## to `remote/prompts.nim`, the door rule let it through until it held `core/reads/`
## (`importsPointDown`). An export rule that held the three modules by a fixed list let
## through `export later` of a read module imported later (`exportCheckerCatchesViolations`).
## Searching the whole signature, past the parameter parentheses, took `context(): var
## ProjContext` and `foo(x: int): var int` (one line, and a wrapped signature whose `)`
## shares a line with the return type) as a `var` parameter (`varCheckerCatchesViolations`).
## Reading a name as identifier characters only left a backtick routine unlistable by
## `=wasMoved`, and listing an empty name cleared every such routine in the file.
## With `core/flows/` out of the door rule, `import ../../core/flows/base` in a window module
## passed (`importCheckerCatchesViolations`: "a window module imported a flow"). With `flows/`
## out of the export rule's held names, `export base` and `export flowSurvey except x` passed
## (`exportCheckerCatchesViolations`: "a flow module was exported"), and out of its paths,
## `export flows/base except ignore` ("a flow module's path was exported"). With the modules of
## `core/flows/` not measured, a routine of `MaxLines` lines there was listed nowhere
## (`flowCheckerCatchesViolations`: "a flow's long routine was not measured").
## Dropping the pair that lets `core/app/relaunch` import `core/app/lifecycle` failed
## `importsPointDown`: "core/app/relaunch imports core/app/lifecycle". Likewise
## `core/app/leaveask`, `core/app/defaultproject` and `core/app/surveywork`.
## Without the pair that lets `core/flows/project` import `core/flows/base`,
## `importsPointDown` failed: "core/flows/project imports core/flows/base".
## With backslashes in the source prefix, Windows counted every long routine of
## core/state.nim under IncludedLong and reported it missing from LongRoutines.
## Without the records flow's endMemoryWork entry, its 67 lines failed FlowLong.
## Without the records flow's takeImported entry, its 61 lines failed FlowLong.
## Without the records flow's treatAs entry, its 67 lines failed FlowLong.
## Without the mapqc-to-plots pair, the import rule refused the vibrator profile refresh.
## Without the mapqc-to-panelviews pair, the import rule refused the calls that refresh and
## resample panels when the first-break model changes.
## With either QC storage pair removed on its own, importsPointDown named mapqc's import
## of base for command refusals or survey for marking the project document changed.
## With any one of the four pairs of `core/flows/records` removed on its own, `importsPointDown`
## failed: "core/flows/records imports core/flows/<base, geometry, plots or survey>".
## The old plot lengths failed after sharing the force and extracting the converter update.
## The old Map QC procedure lengths failed the flow check after adding low SNR.
## Without the module-exception check, `export shottable except listed` passed
## (`exportCheckerCatchesViolations`: "shottable.listed is reachable through core/state").
## Planting `export shottable except view` in core/state failed `importsPointDown`.
## Without the single-module check, `export command, appstate except Pending` reported
## two problems. Without the list of known names, `importsPointDown` rejected `crsstate.placeOf`.
## Omitting the FlowLong entry for the moved editTraces failed because it is 112 lines.
## Omitting either surveygate entry made importsPointDown reject the corresponding
## import of the reading choices or preview summary.
## Without the transfer flow's AllowedImports entries, importsPointDown reported its
## imports of core/flows/base and core/flows/files.
## Omitting stepTrace from FlowLong failed the check on its 61 lines in the plots flow.

import std/[algorithm, os, parseutils, sequtils, strutils, tables]

const
  srcRoot = currentSourcePath().parentDir.parentDir / "src"
  srcDir = srcRoot / "viewSEG"
  MaxLines = 60
  MaxFileLines = 3000
  KnownQualifiedExports = [
    "vendormaps.sameMaps", "project.choicesFor", "project.joinFile", "project.localProjectPath",
    "project.relocateDataFolder", "jobcountsstate.JobCountRun", "crsstate.placeOf"]
  # Routines that change what outlives the call: a hold or a kept join (`SurveyState`), a
  # copy kept in step with the records thread (`MapCounts`, `MapFold`), a request sent or
  # posted to a thread, a job submitted, a sort in progress. A read calls none of them.
  WriterCalls = ["holdGeometry", "holdRef", "holdShotCalls", "holdSurvey", "keepJoin",
    "syncMapCounts", "syncMapFold", "followMapCounts", "followMapFold", "shotSortStep",
    "noteClosed", "follow", "advanceTableSort", "advanceFrom", "send", "post", "submit"]
  # Calls that change their first argument, or the receiver of a dotted call.
  ChangeCalls = ["add", "incl", "excl", "del", "delete", "insert", "inc", "dec", "setLen",
    "clear", "reset", "swap", "pop"]
  # Routines of core/reads/ with a `var` parameter: (module, routine, why every caller passes
  # a local). A read fills only the caller's own local; one that is handed a state field or
  # anything behind a ref writes, and does not belong in a read. A line whose routine is gone
  # fails, as does a routine with a `var` parameter that no line names.
  VarReads = [
    ("core/reads/project.nim", "readRow",
      "takeEditsWritten, takeMade and takeJoinedEdits pass their local `problems` lists"),
    ("core/reads/spectra.nim", "spread",
      "openSpectrum passes its local `traces` and liveTraces passes its local `list`"),
    ("core/reads/panels.nim", "pointerQuery",
      "followAnswer passes its local `q`"),
    ("core/reads/panels.nim", "signatureQueryOf",
      "followAnswer passes its local `q`"),
    ("core/reads/panels.nim", "fileQueryOf",
      "followAnswer passes its local `q`"),
    ("core/reads/survey.nim", "copyKept",
      "underlayCommand passes `r`, a local moved out of the underlay list")]
  Question = "Could this live in the feature's module under core/app/?"
  # (importer, imported) let through the import rule. A pair that is gone fails.
  AllowedImports = [
    # The edit list combines in-memory file, panel and survey reads.
    ("core/reads/traceedits", "core/reads/files"),
    ("core/reads/traceedits", "core/reads/helpers"),
    ("core/reads/traceedits", "core/reads/panels"),
    ("core/reads/traceedits", "core/reads/survey"),
    ("core/app/foldcopy", "core/app/mapfold"),
    ("core/app/gatheredits", "core/app/gathersources"),
    ("core/app/jobcountadd", "core/app/jobcountcommit"),
    ("core/app/jobcountadd", "core/app/jobcountpark"),
    ("core/app/jobcountadd", "core/app/jobcountplan"),
    ("core/app/jobcountplan", "core/app/jobcountcommit"),
    ("core/app/jobcountsstate", "core/app/jobcountcommit"),
    ("core/app/jobcountsstate", "core/app/jobcounttabs"),
    ("core/app/shotimport", "core/app/shotcalls"),
    ("core/app/shotimport", "core/app/shottable"),
    ("core/app/shottable", "core/app/shotcalls"),
    # The window edits the same SpsChoices value that Import reads.
    ("core/app/surveydraft", "core/app/surveyrequest"),
    # Import shares the range wording with the Columns pane and uses the row's summary.
    ("core/app/surveygate", "core/app/surveycolumns"),
    ("core/app/surveygate", "core/app/surveypreview"),
    ("core/app/surveygate", "core/app/surveyrequest"),
    ("core/app/surveystate", "core/app/joinreports"),
    ("core/app/surveystate", "core/app/shottable"),
    ("core/app/surveystate", "core/app/surveycount"),
    ("core/app/surveystate", "core/app/surveywork"),
    # passes on the new-start request; the decision lives in lifecycle
    ("core/app/relaunch", "core/app/lifecycle"),
    # passes on the leave question; the decision lives in lifecycle
    ("core/app/leaveask", "core/app/lifecycle"),
    # passes on the default project and what waits for an open; the decision lives in lifecycle
    ("core/app/defaultproject", "core/app/lifecycle"),
    # passes on a survey leave held until survey work ends; the decision lives in lifecycle
    ("core/app/surveywork", "core/app/lifecycle"),
    # the survey's load side calls the shared writers (ignore, offer, the pins) below it
    ("core/flows/survey", "core/flows/base"),
    # the open cycle calls the shared writers (ignore, the log) below it
    ("core/flows/project", "core/flows/base"),
    # An adopted project can relist its data and refresh marked files.
    ("core/flows/project", "core/flows/files"),
    # a project open adopts the map layers the survey loaded, by `adoptMapFile`
    ("core/flows/project", "core/flows/survey"),
    # leaving drops underlays and hands pending edits over to the records store;
    # dropping session rules and moves can refresh the plots and file positions
    ("core/flows/project", "core/flows/geometry"),
    ("core/flows/project", "core/flows/plots"),
    ("core/flows/project", "core/flows/records"),
    # a panel's view calls the shared writers below it
    ("core/flows/panelviews", "core/flows/base"),
    # dropping session rules and moves, leaving, a file shown and a picked model resample
    # the panels
    ("core/flows/project", "core/flows/panelviews"),
    ("core/flows/records", "core/flows/panelviews"),
    ("core/flows/files", "core/flows/panelviews"),
    # first-break model changes can also refresh the windows around them
    ("core/flows/mapqc", "core/flows/panelviews"),
    # a folder QC profile updates the forces in open Vibrator windows
    ("core/flows/mapqc", "core/flows/plots"),
    # the FFT windows call the shared writers below them
    ("core/flows/fftwindows", "core/flows/base"),
    # the analysis windows take a window's kills, reversals and own filters and the FFT
    # windows' follow from them, and ask a restored one's spectrum
    ("core/flows/plots", "core/flows/fftwindows"),
    # a file opened again asks its FFT windows again; a picked model is made with the own
    # filters and reversals of the traces
    ("core/flows/files", "core/flows/fftwindows"),
    ("core/flows/mapqc", "core/flows/fftwindows"),
    # the analysis windows call the shared writers below them (the log line of a
    # refused command, an edit and the settings kept, the close of a file a following window
    # let go)
    ("core/flows/plots", "core/flows/base"),
    # a vibrator plot's roles and weights kept in the project's document are written later
    ("core/flows/plots", "core/flows/survey"),
    # An archive choice marks the project changed, refreshes correlation and updates plots.
    ("core/flows/references", "core/flows/base"),
    ("core/flows/references", "core/flows/files"),
    ("core/flows/references", "core/flows/plots"),
    ("core/flows/references", "core/flows/survey"),
    # Transfers use shared job holds and command refusals, including the survey work check.
    ("core/flows/transfer", "core/flows/base"),
    ("core/flows/transfer", "core/flows/files"),
    # The shot log shows records, pins the trace-map job's inputs and stops obsolete maps;
    # what its jobs bring back is held through the records flow's pins and the survey flow's
    # holds, and marks the project document changed.
    ("core/flows/shotlog", "core/flows/base"),
    ("core/flows/shotlog", "core/flows/files"),
    ("core/flows/shotlog", "core/flows/project"),
    ("core/flows/shotlog", "core/flows/records"),
    ("core/flows/shotlog", "core/flows/survey"),
    # Replacing a file closes unused sessions and keeps files used by analysis windows.
    ("core/flows/files", "core/flows/base"),
    ("core/flows/files", "core/flows/plots"),
    # Opening a survey file loads it. A replacement can restore the survey join.
    ("core/flows/files", "core/flows/survey"),
    # Storing QC settings uses shared refusals and marks the project document changed.
    ("core/flows/mapqc", "core/flows/base"),
    ("core/flows/mapqc", "core/flows/survey"),
    # The position check compares the file and survey in the units shown on the map.
    ("core/flows/mapqc", "core/flows/geometry"),
    # Applying station moves pauses and resumes readers through the shared writers, and reads
    # a file's positions again when its keys moved.
    ("core/flows/geometry", "core/flows/base"),
    ("core/flows/geometry", "core/flows/survey"),
    # The files flow admits a survey load, shows a listed shot, replaces the main panel's
    # file when showing a shot record or a receiver gather, words the gather, mirrors its edits,
    # notes its source files and keeps the index cache.
    ("core/flows/geometry", "core/flows/files"),
    # A changed list of station moves or trace rules queues the open files' moves, resamples the
    # panels, marks the project document changed and is edited through the shared overlay.
    ("core/flows/records", "core/flows/base"),
    ("core/flows/records", "core/flows/geometry"),
    ("core/flows/records", "core/flows/plots"),
    ("core/flows/records", "core/flows/survey"),
    # Matching content queues file hashes and refreshes edits shared by open paths.
    ("core/flows/records", "core/flows/files"),
  ]
  AllowedIncludes: array[0, (string, string)] = []
  # The routines of core/state.nim of `MaxLines` lines or more, each with its length.
  LongRoutines = [
    ("shutdown", 109),
    ("followInspect", 189),
    ("onFinished", 189),
    ("takeWatched", 62),
    ("namePattern", 81), ("outputText", 78),
    ("outputBinary", 78),
    ("applyCommand", 281),
    ("drainInbox", 250)]
  ## The same for the files `include`d into it: (file below src/viewSEG, name, length).
  IncludedLong: array[0, (string, string, int)] = []
  ## The same for the modules of core/flows/: (file below src/viewSEG, name, length).
  FlowLong = [
    ("core/flows/references.nim", "takeReferences", 81),
    ("core/flows/shotlog.nim", "selectShotRows", 64),
    ("core/flows/records.nim", "treatAs", 67),
    ("core/flows/records.nim", "stationMove", 77),
    ("core/flows/records.nim", "confirm", 63),
    ("core/flows/records.nim", "endMemoryWork", 67),
    ("core/flows/records.nim", "editTraces", 112),
    ("core/flows/records.nim", "takeImported", 61),
    ("core/flows/records.nim", "takeMade", 66),
    ("core/flows/geometry.nim", "underlayCommand", 99),
    ("core/flows/geometry.nim", "takeUnderlay", 64),
    ("core/flows/base.nim", "show", 82),
    ("core/flows/base.nim", "closeSession", 107),
    ("core/flows/survey.nim", "takeSurvey", 115),
    ("core/flows/survey.nim", "finishImport", 75),
    ("core/flows/survey.nim", "startJoin", 100),
    ("core/flows/survey.nim", "endJoin", 98),
    ("core/flows/survey.nim", "takeJoinPlan", 60),
    ("core/flows/panelviews.nim", "requestView", 105),
    ("core/flows/fftwindows.nim", "openSpectrum", 70),
    ("core/flows/panelviews.nim", "refreshAround", 61),
    ("core/flows/plots.nim", "chosenReferenceFor", 64),
    ("core/flows/plots.nim", "askPlot", 121),
    ("core/flows/plots.nim", "openPlot", 128),
    ("core/flows/plots.nim", "showPlot", 147),
    ("core/flows/plots.nim", "repick", 85),
    ("core/flows/panelviews.nim", "stepTrace", 63),
    ("core/flows/files.nim", "startCorrelate", 66),
    ("core/flows/files.nim", "takeCorrelate", 61),
    ("core/flows/files.nim", "carryOver", 69),
    ("core/flows/files.nim", "adoptOpened", 140),
    ("core/flows/mapqc.nim", "followFirstBreaks", 85),
    ("core/flows/mapqc.nim", "filterHits", 74),
    ("core/flows/mapqc.nim", "followRecordQc", 89)]
  # (module.Type, its exported fields). Shrinks only.
  OpenFields = [
    ("appstate.Notice",
      "severity text serial"),
    ("appstate.ProjectState",
      "dir doc owner folders originals offer survey surveyNote restoreMs " &
      "revision"),
    ("appstate.MemoryList",
      "records problems listing listed revision"),
    ("appstate.AppState",
      "rulesRevision mapCounts mapFold agentLevel askBook askPass"),
    ("crsstate.CrsTail",
      "keepPath keepDef setProject say sev reopen waited"),
    ("gatheredits.SourceFacts",
      "opened same wait"),
    ("gatheredits.OpenedWrite",
      "kind content revision extra savedRev"),
    ("gatheredits.WriteEntry",
      "path key opened make content sent sentRev"),
    ("gatheredits.Written",
      "entries results refused failed"),
    ("gathersources.SourceLook",
      "path traces identity modified standing content revision lists why"),
    ("jobcountadd.AddBits",
      "paths folder subfolders access scratchDir choice"),
    ("jobcountcommit.AddStep",
      "path readable commit"),
    ("jobcountcommit.FileOutcome",
      "path ordinal applied why"),
    ("jobcountcommit.JobCountRun",
      "applied generation kind why outcomes"),
    ("jobcountcommit.CountSinkObj",
      "run usedSpec"),
    ("jobcountcommit.AddFeedObj",
      "call"),
    ("jobcountcommit.FileAskObj",
      "call"),
    ("jobcountcommit.ClearAskObj",
      "call"),
    ("jobcountplan.CountedFile",
      "path content readable rows"),
    ("jobcountplan.CountedSelection",
      "kind inputs generation shotRevision grid gridSpec files"),
    ("jobcountpoll.CountPollAnswer",
      "state page why"),
    ("jobcountsstate.JobCountRequest",
      "key spec work sink fresh paths folder subfolders inputs"),
    ("jobcountsstate.JobCountsState",
      "tabs job"),
    ("joinreports.JoinReport",
      "serial session name outcome words unmatched heldAtJoin flaggedStationRanges"),
    ("mapcounts.StationLook",
      "found measured value samples shots tip"),
    ("recordspage.OpenContent",
      "content candidates"),
    ("lifecycle.StartRequest",
      "project by reopenLast lastProject defaultProject recentFolder"),
    ("lifecycle.StartPath",
      "path project"),
    ("lifecycle.StartChoice",
      "dir by makeDefault files quiet"),
    ("lifecycle.CarriedOn",
      "agent socket level levelGiven fullscreen"),
    ("reportruns.FolderRun",
      "serial job listJob stage folder subfolders sink listSink why"),
    ("reportruns.AnsweredStop",
      "held also"),
    ("shotcalls.ShotCallSource",
      "x o join"),
    ("shotimport.ShotQuestion",
      "asked name missing"),
    ("shotimport.ShotImported",
      "name source read left"),
    ("shotimport.MapOffer",
      "open review name map log"),
    ("shottable.ShotTableView",
      "revision ids columns columnIds sorts view index layer"),
    ("shottable.ShotTableSinkObj",
      "table why left"),
    ("shottable.ShotStep",
      "shot column columnId before after beforeSort afterSort"),
    ("shottable.ShotEditSinkObj",
      "edited asked why"),
    ("shottable.CatalogueEdit",
      "why refused shot column before"),
    ("surveystate.SurveyHolds",
      "held left pins pinsLeft joined joinedFrom"),
    ("surveystate.Loading",
      "job path session order"),
    ("surveystate.Joining",
      "job step session loads waits outcome words path name files options units geometry " &
      "relations reused plan survey joined paused auto carried by"),
    ("surveystate.Joined",
      "session files options units plan survey words geometry relations"),
    ("surveystate.SurveyState",
      "layers loading droppedLoads checking leftChecks joining joins joinReports " &
      "batchSurvey surveyLeave surveyDbJobs surveyCount")]
  # Every loose field of `AppState`, by the group of fields it belongs to. Shrinks only.
  OwnerOf = [
    ("crs",
      "underlays underlayNext gridDirs"),
    ("lifecycle",
      "project openRefusal openRefusals"),
    ("qc",
      "spreads derived shots recordQc breaks breaksReplaced breakRevisions breakViews arounds " &
      "breakFilters"),
    ("transfer",
      "cutJob gatherJob backupJob importJob importHold importFolder importPath " &
      "importReopenOnClose importReopenStore folderCopyState folderCopyAt folderCopySize localAt " &
      "folderCopySerial folderCopyPending cutSink cutOutcome cutPath exports editImports"),
    ("shot log",
      "spsJob spsSink spsOutcome spsPath spsRevision shotStoreJobs follow shotRows stJob " &
      "stSink stKey " &
      "stMap stHave stWant stSelRev stShown stRemoved followTrace followShown shotLogsRev " &
      "shotWork"),
    ("recording facts",
      "recJob recSink recPath recKey recFacts recHave recWhy vfJob vfKey vfLists vendor kindJob " &
      "kindCache"),
    ("records and memory",
      "earlier earlierSaid records recordsStore recordsState recordsWhy recordsPath recordsHome " &
      "userRecordsPath recordsSaid writeSaid heldMail bound parked recRequests remembered " &
      "memoryList memoryJob memoryExpect memoryRetired memoryLooks lookGiven memoryWork"),
    ("references and correlation",
      "sigChoices pairSearch pairAnswers refsHome refs " &
      "lastFolderTried sessionHundreds refsLoaded refsRev correlateOn " &
      "correlateNote profileNoted profileNoteBase profileNoteAt profileNoteFile correlateSaid " &
      "picksSaid correlateLimit correlateRef correlateGen correlate correlateRetired refViews " &
      "pilotShown"),
    ("edits and treat-as",
      "edits editKey editsMoved noEdits noEffective rulesRevision effective treats treatsKept " &
      "treatsPending treatsOwn treatsOwnKept treatsTouched treatJobs treatParts"),
    ("settings, overlays and layouts",
      "settings agentLevel askBook askPass moveOverlay ruleOverlay subfolderOverlay " &
      "patternOverlay textOverlay binaryOverlay auxOverlay sensorOverlay vibProfileOverlay " &
      "vibWeightsOverlay notKept keptUndo keptRedo configDir keepsSettings savedLayouts " &
      "themeNames defaults settingsRev kept keptRev savedRev changedAt arrangement windows " &
      "keptWindows windowsRev layoutRev layoutSaved layoutAt layoutOnDisk persistAt saves " &
      "layoutList loaded loads"),
    ("inspect",
      "selection hoverNote linked inspect chosenFrom asked inspectGen answerGen traceReads " &
      "ownPositions ownAsking ownReadCount inspector leftInspectors"),
    ("station moves and leap",
      "moveBases moveQueue movesJob movesPaused movesSession movesRevision " &
      "movesChanged movesDone leapGen leapQueue leapJob leapPaused leapSession leapName " &
      "leapRevision leapChanged leapDone"),
    ("analysis",
      "spectra spectrumGen liveKey spectrumReader leftSpectrumReaders plots plotGen " &
      "analysisReader leftAnalysisReaders"),
    ("sessions",
      "sessions opening closing files showFound jump unmatched oldScans quietScan unread " &
      "prepareWanted preparing prepared prepareFailed watch watchEvery reopens openChoices " &
      "stoppedWaiting followed followedUpTo onDiskSaid listedBy openedBy importsBy nextFile " &
      "nextBase"),
    ("panels",
      "panels auxOpen heldBack auxOnNoted speeds tiles nextPanel nextTile readers"),
    ("infrastructure",
      "log scratch inbox disk closer logFile logged notices nextNotice scalesNoted scalesStamp " &
      "mail indexCache jobs"),
    ("map",
      "map")]

func indentOf(line: string): int =
  while result < line.len and line[result] == ' ':
    inc result

func isCode(line: string): bool =
  ## Whether `line` holds more than blanks and a comment.
  let at = indentOf(line)
  at < line.len and line[at] != '#'

func identAt(line: string; at: int): string =
  ## The identifier that starts at `line[at]`; "" when none does.
  var stop = at
  while stop < line.len and line[stop] in IdentChars:
    inc stop
  line.substr(at, stop - 1)

func declaredTypes(text: string): seq[string] =
  ## The names of the types `text` declares at top level.
  result = @[]
  var inSection = false
  for line in text.splitLines:
    if line.isCode:
      if indentOf(line) == 0:
        inSection = line.strip == "type"
        if line.startsWith("type "):
          result.add identAt(line, 5)
      elif inSection and indentOf(line) == 2 and line[2] in {'A'..'Z'} and '=' in line:
        result.add identAt(line, 2)

func unreadableFieldSplit(text: string): string =
  ## "" when `AppState`'s fields are a flat list this scan can read, else why it cannot: a
  ## `when` or `case` (or an `of`, `elif` or `else` branch of one), or a field line with no
  ## `:`, as the first line of names written over two. The caller fails with this rather
  ## than skip the fields.
  result = ""
  var inside = false
  for line in text.splitLines:
    if line.startsWith("  AppState* = object"):
      inside = true
    elif inside and line.isCode:
      if indentOf(line) < 4:
        break
      let word = identAt(line, indentOf(line))
      if word in ["when", "case", "of", "elif", "else"]:
        return "the scan cannot read a `when`/`case` field list and must be taught it"
      if indentOf(line) == 4 and ':' notin line.split('#')[0]:
        return "the scan cannot read the field line `" & line.strip & "`: it has no `:`"

func appStateFields(text: string): seq[tuple[name, kind: string]] =
  ## Each field of `AppState` in `text` with its type as written on the field's first line,
  ## a default left off. A field line is indented four spaces: `name*, other: Type ## doc`.
  result = @[]
  var inside = false
  for line in text.splitLines:
    if line.startsWith("  AppState* = object"):
      inside = true
    elif inside and line.isCode:
      if indentOf(line) < 4:
        break
      let colon = line.find(':')
      if indentOf(line) == 4 and colon >= 0:
        let kind = line.substr(colon + 1).split('#')[0].split('=')[0].strip
        for part in line.substr(0, colon - 1).split(','):
          result.add (identAt(part.strip, 0), kind)

func fieldProblems(fields: openArray[tuple[name, kind: string]];
    owned: openArray[(string, string)]; featureTypes: openArray[string]): seq[string] =
  ## `owned` is (group, the names of its fields, blank-separated).
  result = @[]
  var listed: seq[string] = @[]
  for (group, names) in owned:
    for name in names.splitWhitespace:
      if name in listed:
        result.add "OwnerOf names `" & name & "` twice"
      listed.add name
  for (name, kind) in fields:
    if name notin listed and kind notin featureTypes:
      result.add "AppState has a new field `" & name & ": " & kind & "`. " & Question &
        " Give it a type declared there."
  for name in listed:
    if not fields.anyIt(it.name == name and it.kind notin featureTypes):
      result.add "AppState has no loose field `" & name & "`: drop it from OwnerOf" &
        " (the list only shrinks)."

func scannedForOpenFields(file: string): bool =
  ## Whether `OpenFields` reads the exported fields of the object types in `file`.
  ## `file` is the source's path below src/viewSEG, with `.nim`.
  file.startsWith("core/app/") or file == "core/appstate.nim"

func exportedFields(text: string): seq[tuple[kind, field: string]] =
  ## Each exported field of each object type `text` declares at top level, `ref` and `ptr`
  ## objects and variant branches included.
  result = @[]
  var
    inSection = false
    typeIndent = 0
    kind = ""  # the object type being read; "" outside one
    names = "" # field names whose `:` is on a later line
  for raw in text.splitLines:
    let line = raw.split('#')[0].strip(leading = false)
    if not line.isCode:
      continue
    let indent = indentOf(line)
    var declaration = ""
    if indent == 0:
      inSection = line == "type"
      kind = ""
      if line.startsWith("type "):
        declaration = line.substr(5)
    elif inSection and indent == 2:
      kind = ""
      declaration = line.strip
    elif kind.len > 0 and indent > typeIndent:
      var field = names & line.strip
      names = ""
      if field.startsWith("case "):
        field = field.substr(5)
      let colon = field.find(':')
      if colon < 0:
        if field.endsWith(","):
          names = field
      else:
        for part in field.substr(0, colon - 1).split(','):
          let name = part.split('{')[0].strip
          if name.endsWith("*"):
            result.add (kind, name.substr(0, name.len - 2))
    let equals = declaration.find('=')
    if equals >= 0:
      var body = declaration.substr(equals + 1).strip
      body.removePrefix("ref ")
      body.removePrefix("ptr ")
      if identAt(body, 0) == "object":
        kind = identAt(declaration, 0)
        typeIndent = indent

func openProblems(found: openArray[(string, string)];
    listed: openArray[(string, string)]): seq[string] =
  ## `found` is (module.Type, field); `listed` is (module.Type, its fields, blank-separated).
  result = @[]
  var before: seq[(string, string)] = @[]
  for (kind, names) in listed:
    for name in names.splitWhitespace:
      before.add (kind, name)
  for (kind, name) in found:
    if (kind, name) notin before:
      result.add kind & " exports a new field `" & name &
        "`. Keep it private and give it an accessor or a proc."
  for (kind, name) in before:
    if (kind, name) notin found:
      result.add kind & " exports no field `" & name & "`: drop it from OpenFields."

func importedAs(item: string): seq[tuple[module, alias: string]] =
  ## `a/[b, c as e]` as `a/b` with no alias and `a/c` with the alias `e`.
  result = @[]
  var
    depth = 0
    start = 0
  for i in 0..item.len:
    if i == item.len or (item[i] == ',' and depth == 0):
      let part = item.substr(start, i - 1)
      let open = part.find('[')
      if open >= 0:
        for (inner, alias) in importedAs(part.substr(open + 1, part.rfind(']') - 1)):
          result.add (part.substr(0, open - 1).replace(" ", "") & inner, alias)
      else:
        let named = part.split(" as ")
        let name = named[0].replace(" ", "")
        if name.len > 0:
          result.add (name, if named.len > 1: named[1].strip else: "")
      start = i + 1
    elif item[i] == '[':
      inc depth
    elif item[i] == ']':
      dec depth

func expanded(item: string): seq[string] =
  ## `a/[b, c as e]` as `a/b` and `a/c`.
  importedAs(item).mapIt(it.module)

func importStatements(text: string;
    words: openArray[string] = ["import", "include", "from"]): seq[string] =
  ## The module list of each import, include and from statement of `text` (of each statement
  ## that starts with one of `words`), its lines joined.
  result = @[]
  var
    open = false
    column = 0
    body = ""
  for raw in text.splitLines:
    let line = raw.split('#')[0].strip
    if line.len == 0:
      continue
    if open and (indentOf(raw) > column or body.count('[') > body.count(']')):
      # keep words on two lines apart, as in `from x import` with the names below
      if body.len > 0 and body[^1] notin {',', '[', '/'} and line[0] notin {',', ']', '/'}:
        body.add ' '
      body.add line
    else:
      if open:
        result.add body
        open = false
      for statement in line.split(';'):
        var s = statement.strip
        if s.startsWith("when ") or s.startsWith("if ") or s.startsWith("else:"):
          s = s.substr(s.find(':') + 1).strip # `when x: import y`
        let word = identAt(s, 0)
        if word in words:
          open = true
          column = indentOf(raw)
          body = s.substr(word.len).strip
  if open:
    result.add body

func importedModules(file, text: string): seq[tuple[module: string; all: bool]] =
  ## The modules `text` imports, as paths below src/viewSEG without `.nim`, each with whether
  ## it is imported `{.all.}`; `file` is the importing module's path in the same form. A name
  ## that is no relative path is read as the module beside `file`, as Nim looks there first.
  result = @[]
  for statement in importStatements(text):
    let modules = statement.split(" import ")[0].split(" except ")[0]
    for item in expanded(modules.replace("\"", "")):
      let pragma = item.find('{')
      var name = if pragma < 0: item else: item.substr(0, pragma - 1)
      let all = pragma >= 0 and "all" in item.substr(pragma)
      name.removeSuffix(".nim")
      let parts = name.split('/')
      if parts[0] == "viewSEG":
        result.add (parts[1..^1].join("/"), all)
      elif parts[0] in ["ui", "remote"]:
        result.add (name, all)
      elif parts[0] notin ["std", "pkg"]:
        result.add (normalizedPath(file.parentDir / name).replace('\\', '/'), all)

func layerOf(module: string): string =
  ## The layer of `module` the import rule knows; "" for any other module.
  if module.startsWith("core/app/"): "app"
  elif module == "core/appstate": "aggregate"
  elif module.startsWith("core/reads/"): "reads"
  elif module.startsWith("core/flows/"): "flows"
  else: ""

func importProblems(file, text: string; modules: openArray[string];
    allowed: openArray[(string, string)]): seq[string] =
  ## The imports of module `file` that do not point down. `modules` are the sources there
  ## are: a name that is none of them is a library's.
  result = @[]
  let banned = case layerOf(file)
    of "app": @["app", "aggregate", "reads", "flows"]
    of "aggregate": @["reads", "flows"]
    of "reads": @["flows", "reads"]
    of "flows": @["flows"]
    else: return
  for (module, _) in importedModules(file, text):
    if module in modules and (module == "core/state" or module.startsWith("ui/") or
        module.startsWith("remote/") or layerOf(module) in banned) and
        (file, module) notin allowed:
      result.add file & " imports " & module & ". " & Question &
        " A feature takes what it needs as arguments and returns what others must do;" &
        " only otherwise add the pair to AllowedImports."

func doorProblems(file, text: string): seq[string] =
  ## `file` is a module path below src/viewSEG, without `.nim`. A file under ui/, remote/
  ## or view/ imports core/state, not core/appstate nor a module of core/reads/ or
  ## core/flows/.
  result = @[]
  if file.split('/')[0] notin ["ui", "remote", "view"]: return
  for (module, _) in importedModules(file, text):
    if module == "core/appstate" or module.startsWith("core/reads/") or
        module.startsWith("core/flows/"):
      result.add file & " imports " & module & ": ui/, remote/ and view/ import core/state."

func exportProblems(file, text: string): seq[string] =
  ## `file` is a module path below src/viewSEG, without `.nim`. core/state passes on
  ## appstate's names, and a read or flow module's, by a list of them: `export appstate`,
  ## `export reads/x` or `export flows/x`, whole or with `except`, exports the module symbol
  ## too, and `appstate.X` then reaches every name it holds back. Held: `appstate`, every
  ## `reads/` and `flows/` path, and the name each import of a read or flow module gives it
  ## (its alias, else its own). Other module exports may only use `except` for the
  ## qualified names listed in KnownQualifiedExports.
  result = @[]
  if file != "core/state": return
  var held = @["appstate"]
  for statement in importStatements(text, ["import"]):
    for (module, alias) in importedAs(statement.split(" except ")[0]):
      if "reads/" in module or "flows/" in module:
        held.add(if alias.len > 0: alias else: module.splitPath.tail)
  for statement in importStatements(text, ["export"]):
    let parts = statement.split(" except ", maxsplit = 1)
    let names = expanded(parts[0])
    for name in names:
      if name in held or name.startsWith("reads/") or name.startsWith("flows/"):
        result.add file & " exports the module " & name & ": list the names it passes on" &
          " (`export AppState, Notice, ...`), or `" & name & ".X` reaches the ones held back."
      elif parts.len == 2 and names.len == 1:
        for exception in parts[1].split(','):
          let qualified = name & "." & exception.strip
          if qualified notin KnownQualifiedExports:
            result.add file & " exports `" & qualified &
              "` through `except`. List the names the module passes on."

func codeOnly(line: string): string =
  ## `line` without its comment and with its string and character literals left empty.
  result = ""
  var
    quote = '\0' # the quote of the literal being skipped
    raw = false  # a string written `r"..."`: no escapes
    i = 0
  while i < line.len:
    let c = line[i]
    if quote != '\0':
      if c == '\\' and not raw:
        inc i
      elif c == quote:
        quote = '\0'
        result.add c
    elif c == '#':
      break
    else:
      let named = i > 0 and line[i - 1] in IdentChars
      # an apostrophe after a digit is a number's suffix, as in `1'u8`
      if c == '"' or (c == '\'' and not named):
        quote = c
        raw = named
      result.add c
    inc i

func usesPrivateAccess(text: string): bool =
  ## Whether the code of `text` names `privateAccess`, in any of Nim's spellings of it.
  const Name = "privateAccess"
  for line in text.splitLines:
    for word in codeOnly(line).split(AllChars - IdentChars):
      if word.len > 0 and word[0] == Name[0] and cmpIgnoreStyle(word, Name) == 0:
        return true
  false

func accessProblems(file, text: string): seq[string] =
  ## `file` is the source's path below src/viewSEG, with `.nim`.
  result = @[]
  if file != "core/state.nim" and not file.startsWith("core/reads/") and
      not file.startsWith("core/flows/") and usesPrivateAccess(text):
    result.add file & " uses privateAccess: only core/state.nim, core/reads/ and" &
      " core/flows/ may. " & Question
  for (module, all) in importedModules(file, text):
    if all and module in ["core/state", "core/appstate"]:
      result.add file & " imports " & module & " {.all.}: export what it needs, or move it."

func rootedAtState(text: string): bool =
  ## Whether the expression `text` starts with the `state` parameter, as in `state.x`.
  text.startsWith("state.") or text.startsWith("state[")

func assignsTo(code: string): string =
  ## The target of the assignment the statement `code` is (`=` or a compound `+=` and the
  ## like, not a comparison), stripped; "" when it is none.
  result = ""
  var depth = 0
  for i, c in code:
    case c
    of '(', '[', '{': inc depth
    of ')', ']', '}': dec depth
    of '=':
      let before = if i > 0: code[i - 1] else: ' '
      let after = if i + 1 < code.len: code[i + 1] else: ' '
      if depth == 0 and after != '=' and before notin {'=', '<', '>', '!'}:
        return code.substr(0, i - 1).strip(chars = Whitespace + {'+', '-', '*', '/', '&'})
      if depth == 0: return
    else: discard

func writeProblems(file, text: string): seq[string] =
  ## `file` is the source's path below src/viewSEG, with `.nim`. A routine of `core/reads/`
  ## changes nothing that outlives the call: it calls none of `WriterCalls`, assigns to no
  ## part of `state` and changes none with a `ChangeCalls` call. A `var` parameter it fills
  ## is the caller's to give, a read only when every caller passes a local (this scan cannot
  ## see callers: `varReadProblems` makes each such routine be listed in `VarReads`). Read
  ## from each line's code, a statement after a `:` on the same line too.
  result = @[]
  if not file.startsWith("core/reads/"): return
  for n, raw in text.splitLines.toSeq:
    let code = codeOnly(raw)
    var statements = @[code.strip]
    let colon = code.find(": ")
    if colon >= 0: statements.add code.substr(colon + 2).strip
    for statement in statements:
      if rootedAtState(assignsTo(statement)):
        result.add file & ":" & $(n + 1) & " assigns to the state: a read changes nothing."
    var i = 0
    while i < code.len:
      if code[i] in IdentStartChars and (i == 0 or code[i - 1] notin IdentChars):
        var e = i
        while e < code.len and code[e] in IdentChars: inc e
        let word = code.substr(i, e - 1)
        let called = e < code.len and code[e] in {'(', ' '}
        if e < code.len and code[e] == '(' and WriterCalls.anyIt(cmpIgnoreStyle(it, word) == 0):
          result.add file & ":" & $(n + 1) & " calls " & word &
            ", which changes what outlives the call: a read changes nothing."
        elif called and ChangeCalls.anyIt(cmpIgnoreStyle(it, word) == 0):
          var s = i - 1 # the receiver of a dotted call: the chain of names before the dot
          if i > 0 and code[i - 1] == '.':
            while s >= 0 and code[s] in IdentChars + {'.', '[', ']'}: dec s
          let target = if i > 0 and code[i - 1] == '.': code.substr(s + 1, i - 2)
            else: code.substr(e + 1).strip
          if rootedAtState(target):
            result.add file & ":" & $(n + 1) & " " & word &
              "s to the state: a read changes nothing."
        i = e
      else:
        inc i

const RoutineWords = ["proc", "func", "template", "iterator", "method", "converter", "macro"]

func parameterText(header: string): string =
  ## The text inside the first parentheses of `header` (nested parentheses included), and
  ## nothing after the `)` that closes them. "" when the routine has no parameter list.
  ## A `var` return type sits outside those parentheses, on one line or wrapped alike.
  let open = header.find('(')
  if open < 0: return
  var
    depth = 0
    e = open
  while e < header.len:
    if header[e] == '(': inc depth
    elif header[e] == ')':
      dec depth
      if depth == 0: return header.substr(open + 1, e - 1)
    inc e

func routineWordName(header, word: string): string =
  ## The name after `word`: the text between backticks, else the identifier characters.
  ## An empty name is not a backtick routine's name, so listing `""` clears nothing.
  let at = header.find(word) + word.len
  var e = at + header.skipWhitespace(at)
  if e < header.len and header[e] == '`':
    let close = header.find('`', e + 1)
    if close > e: return header.substr(e + 1, close - 1)
    return ""
  let start = e
  while e < header.len and header[e] in IdentChars: inc e
  header.substr(start, e - 1)

func varRoutines(text: string): seq[string] =
  ## The names of the routines of `text` that take a `var` parameter, whether the signature
  ## is on one line or wrapped over several. Only `parameterText` is searched for `: var `
  ## or `; var `. A name in backticks is read by `routineWordName`.
  result = @[]
  let lines = text.splitLines.mapIt(codeOnly(it))
  var n = 0
  while n < lines.len:
    let words = lines[n].strip.split({' ', '('})
    if words.len > 1 and words[0] in RoutineWords:
      var header = lines[n]
      var depth = header.count({'(', '['}) - header.count({')', ']'})
      while n + 1 < lines.len and
          (depth > 0 or (not header.contains('(') and not header.contains('='))):
        inc n
        header.add " " & lines[n]
        depth = header.count({'(', '['}) - header.count({')', ']'})
      let name = routineWordName(header, words[0])
      let params = parameterText(header)
      if ": var " in params or "; var " in params:
        result.add name
    inc n

func varReadProblems(sources: openArray[tuple[file, text: string]];
    listed: openArray[(string, string, string)]): seq[string] =
  ## A routine of `core/reads/` with a `var` parameter must be named, with the reason every
  ## caller passes a local, in `listed` (module, routine, reason); a line naming no such
  ## routine, or with no reason, is a problem too.
  result = @[]
  var found: seq[(string, string)] = @[]
  for (file, text) in sources:
    if file.startsWith("core/reads/"):
      for name in varRoutines(text):
        found.add (file, name)
        if not listed.anyIt(it[0] == file and it[1] == name):
          result.add file & ": " & name & " takes a `var` parameter: list it in VarReads with" &
            " the reason every caller passes a local, or it is a writer, not a read."
  for (file, name, why) in listed:
    if (file, name) notin found:
      result.add "VarReads names " & file & " " & name & ", which has no `var` parameter now."
    elif why.len == 0:
      result.add "VarReads names " & name & " with no reason."

type RoutineFrame = object
  isWhen: bool
  indent: int
  headerOpen: bool # a `when`/`elif` whose condition has not reached its colon
  name: string
  first, last: int

func whenOpen(stack: seq[RoutineFrame]): bool =
  for frame in stack:
    if frame.isWhen:
      return true
  false

func routineOpen(stack: seq[RoutineFrame]): bool =
  for frame in stack:
    if not frame.isWhen:
      return true
  false

func headerStillOpen(stack: seq[RoutineFrame]): bool =
  stack.len > 0 and stack[^1].isWhen and stack[^1].headerOpen

func colonBeforeComment(line: string; start: int): bool =
  ## Whether `line` from `start` has a `:` before a `#` comment.
  let hash = line.find('#', start)
  let stop = if hash >= 0: hash else: line.len
  let colon = line.find(':', start)
  colon >= 0 and colon < stop

func routineNameAt(line: string; at: int): string =
  ## The name of the routine whose keyword starts at `line[at]`.
  let word = identAt(line, at)
  line.substr(at + word.len).strip.split({'*', '(', '[', ':', ' ', '{'})[0]

func extendRoutine(stack: var seq[RoutineFrame]; number, indent: int) =
  for i in countdown(stack.high, 0):
    if not stack[i].isWhen:
      if indent > stack[i].indent:
        stack[i].last = number
      break

func routineLengths(text: string): seq[(string, int)] =
  ## Each routine of `text` the long-routine rule measures, with its length, counted as
  ## the header comment says.
  result = @[]
  var
    stack: seq[RoutineFrame] = @[]
    number = 0
  for line in text.splitLines:
    inc number
    let ind = indentOf(line)
    if not line.isCode:
      if line.strip.len > 0:
        extendRoutine(stack, number, ind)
      continue
    var closedWhen = false
    while stack.len > 0 and stack[^1].indent >= ind:
      let top = stack.pop()
      if not top.isWhen:
        result.add (top.name, top.last - top.first + 1)
      elif top.indent == ind:
        closedWhen = true
    let word = identAt(line, ind)
    if routineOpen(stack):
      extendRoutine(stack, number, ind)
    elif word in RoutineWords and (ind == 0 or whenOpen(stack)) and
        not headerStillOpen(stack):
      stack.add RoutineFrame(isWhen: false, indent: ind, name: routineNameAt(line, ind),
        first: number, last: number)
    elif word == "when" and (ind == 0 or whenOpen(stack)) and not headerStillOpen(stack):
      stack.add RoutineFrame(isWhen: true, indent: ind,
        headerOpen: not colonBeforeComment(line, ind))
    elif word in ["else", "elif"] and closedWhen:
      stack.add RoutineFrame(isWhen: true, indent: ind,
        headerOpen: not colonBeforeComment(line, ind))
    elif headerStillOpen(stack) and ind > stack[^1].indent and
        colonBeforeComment(line, ind):
      stack[^1].headerOpen = false
  while stack.len > 0:
    let top = stack.pop()
    if not top.isWhen:
      result.add (top.name, top.last - top.first + 1)

func routineProblems(found, listed: openArray[(string, int)]; limit: int;
    file = "core/state.nim"; listName = "LongRoutines"): seq[string] =
  ## Overloads share a name, so each name's lengths are compared as a sorted list.
  ## `file` is where the routines live; `listName` is the list to edit.
  result = @[]
  var now, before: OrderedTable[string, seq[int]]
  for (name, length) in found:
    if length >= limit:
      now.mgetOrPut(name, @[]).add length
  for (name, length) in listed:
    before.mgetOrPut(name, @[]).add length
  for name, lengths in now:
    if sorted(lengths) != sorted(before.getOrDefault(name)):
      result.add "`" & name & "` of " & file & " is " & sorted(lengths).join(" and ") &
        " lines, " & listName & " says " &
        (if name in before: sorted(before[name]).join(" and ") else: "nothing") & ". " &
        Question & " If it must stay, write the new length in " & listName & "."
  for name in before.keys:
    if name notin now:
      result.add "`" & name & "` of " & file & " is gone or under " & $limit &
        " lines: drop it from " & listName & ", which stays exact."

func includeNames(text: string): seq[string] =
  ## The module names of each `include` in `text`. Comments are dropped and a statement's
  ## lines joined, as `importStatements` does. A `when`, `if`, `elif` or `else` on the same
  ## line is skipped, so `when defined(x): include y` is seen; both branches are named.
  result = @[]
  var
    open = false
    column = 0
    body = ""
    kind = ""
  for raw in text.splitLines:
    let line = raw.split('#')[0].strip
    if line.len == 0:
      continue
    if open and (indentOf(raw) > column or body.count('[') > body.count(']')):
      if body.len > 0 and body[^1] notin {',', '[', '/'} and line[0] notin {',', ']', '/'}:
        body.add ' '
      body.add line
    else:
      if open and kind == "include":
        for name in expanded(body.replace("\"", "")):
          result.add name
      open = false
      kind = ""
      for statement in line.split(';'):
        var s = statement.strip
        if s.startsWith("when ") or s.startsWith("if ") or s.startsWith("elif ") or
            s.startsWith("else:"):
          let colon = s.find(':')
          if colon >= 0:
            s = s.substr(colon + 1).strip
        let word = identAt(s, 0)
        if word in ["import", "include", "from"]:
          open = true
          kind = word
          column = indentOf(raw)
          body = s.substr(word.len).strip
  if open and kind == "include":
    for name in expanded(body.replace("\"", "")):
      result.add name

func placeInclude(name, fromFile: string): string =
  ## Where the compiler looks first for `include name` written in `fromFile`: beside that
  ## file, `.nim` added when the name has none. "" for an empty, `std/` or `pkg/` name:
  ## the scan does not search the path, and the caller fails rather than skip the file.
  var m = name.strip
  let alias = m.find(" as ")
  if alias >= 0:
    m = m.substr(0, alias - 1).strip
  if m.len == 0 or m.startsWith("std/") or m.startsWith("pkg/"):
    return ""
  if not m.endsWith(".nim"):
    m.add ".nim"
  if isAbsolute(m):
    return normalizedPath(m).replace('\\', '/')
  normalizedPath(fromFile.parentDir / m).replace('\\', '/')

proc includedSources(file, text: string; known: Table[string, string]):
    tuple[files: seq[(string, string)]; problems: seq[string]] =
  ## `file` and every file its `include` statements name, recursively, each once. `known`
  ## supplies the text of a path (the checks); anything else is read from disk. An include
  ## that cannot be placed is a problem, not a skip: skipping it would hide its routines.
  var
    files: seq[(string, string)] = @[]
    problems: seq[string] = @[]
    done: seq[string] = @[]
  proc present(path: string): bool =
    known.hasKey(path) or fileExists(path)
  proc read(path: string): string =
    if known.hasKey(path): known[path] else: readFile(path)
  proc walk(file, text: string; depth: int) =
    if depth > 32:
      problems.add "include nesting is past 32, from `" & file &
        "`; a cycle, or a chain the scan was not taught"
      return
    for name in includeNames(text):
      let path = placeInclude(name, file)
      if path.len == 0 or not present(path):
        problems.add "include `" & name & "` from `" & file &
          "` cannot be placed (beside the including file, as the compiler looks first);" &
          " teach the scan where it is, or a file's long routines stay hidden"
      elif path notin done:
        done.add path
        let body = read(path)
        files.add (path, body)
        walk(path, body, depth + 1)
  let root = normalizedPath(file).replace('\\', '/')
  done.add root
  files.add (root, text)
  walk(root, text, 0)
  (files, problems)

proc sourceLabel(path: string): string =
  ## `path` relative to `src/viewSEG` when it lives there, else `path` itself.
  const prefix = srcDir.replace('\\', '/') & "/"
  if path.startsWith(prefix):
    path.substr(prefix.len)
  else:
    path

func longRoutineProblems(found, listed: openArray[(string, string, int)]; limit: int;
    listName: string): seq[string] =
  ## `found` and `listed` are (file, name, length). Each file is checked on its own.
  result = @[]
  var files: seq[string] = @[]
  for (file, _, _) in found:
    if file notin files:
      files.add file
  for (file, _, _) in listed:
    if file notin files:
      files.add file
  for file in files:
    var
      now: seq[(string, int)] = @[]
      before: seq[(string, int)] = @[]
    for (f, name, length) in found:
      if f == file:
        now.add (name, length)
    for (f, name, length) in listed:
      if f == file:
        before.add (name, length)
    for problem in routineProblems(now, before, limit, file, listName):
      result.add problem

func includedPaths(file, text: string): seq[(string, string)] =
  ## Each `include` of `text` as (`file`, the included file), both below src/viewSEG.
  result = @[]
  for name in includeNames(text):
    var path = normalizedPath(file.parentDir / name).replace('\\', '/')
    if not path.endsWith(".nim"):
      path.add ".nim"
    result.add (file, path)

func includeProblems(file, text: string; allowed: openArray[(string, string)]): seq[string] =
  ## `file` is a source under core/, as a path below src/viewSEG with `.nim`.
  result = @[]
  for pair in includedPaths(file, text):
    if pair notin allowed:
      result.add file & " includes " & pair[1] & ". Make it a module that is imported."

func staleProblems(found, allowed: openArray[(string, string)];
    listName: string): seq[string] =
  ## Each pair of `allowed` the sources no longer have.
  result = @[]
  for (file, other) in allowed:
    if (file, other) notin found:
      result.add file & " no longer has " & other & ": drop the pair from " & listName & "."

func flowRoutines(sources: openArray[tuple[file, text: string]]): seq[(string, string, int)] =
  ## (file, name, length) of every routine of the modules of core/flows/ among `sources`
  ## (each a source's path below src/viewSEG, with `.nim`, and its text).
  result = @[]
  for (file, text) in sources:
    if file.startsWith("core/flows/"):
      for (name, length) in routineLengths(text):
        result.add (file, name, length)

func sizeProblems(file, text: string): seq[string] =
  ## `file` is a source below src/viewSEG; only reads and flows are held to a length.
  result = @[]
  if file.startsWith("core/reads/") or file.startsWith("core/flows/"):
    let lines = text.count('\n') + ord(text.len > 0 and text[^1] != '\n')
    if lines > MaxFileLines:
      result.add file & " is " & $lines & " lines, over " & $MaxFileLines &
        ": cut it along what it reads or writes."

proc main*() =
  let state = readFile(srcDir / "core" / "state.nim")
  var sources: seq[tuple[file, text: string]] = @[]       # every source under src/
  for path in walkDirRec(srcRoot):
    if path.endsWith(".nim") or path.endsWith(".nims"):
      sources.add (path.relativePath(srcDir).replace('\\', '/'), readFile(path))
  sort sources

  block fieldsAreListed:
    let aggregate = readFile(srcDir / "core" / "appstate.nim")
    let unread = unreadableFieldSplit(aggregate)
    doAssert unread.len == 0, unread
    var featureTypes: seq[string] = @[]
    for (file, text) in sources:
      if file.startsWith("core/app/"):
        featureTypes.add declaredTypes(text)
    let problems = fieldProblems(appStateFields(aggregate), OwnerOf, featureTypes)
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block openFieldsAreListed:
    var found: seq[(string, string)] = @[]
    for (file, text) in sources:
      if scannedForOpenFields(file):
        for (kind, field) in exportedFields(text):
          found.add (file.splitFile.name & "." & kind, field)
    let problems = openProblems(found, OpenFields)
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block stateIsReachedOnlyFromItsPlaces:
    var
      problems: seq[string] = @[]
      included: seq[(string, string)] = @[]
    for (file, text) in sources:
      problems.add accessProblems(file, text)
      if file.startsWith("core/"):
        problems.add includeProblems(file, text, AllowedIncludes)
        included.add includedPaths(file, text)
    problems.add staleProblems(included, AllowedIncludes, "AllowedIncludes")
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block importsPointDown:
    let modules = sources.mapIt(it.file.changeFileExt(""))
    var
      problems: seq[string] = @[]
      imported: seq[(string, string)] = @[]
    for (file, text) in sources:
      let module = file.changeFileExt("")
      problems.add importProblems(module, text, modules, AllowedImports)
      problems.add doorProblems(module, text)
      problems.add exportProblems(module, text)
      for (other, _) in importedModules(module, text):
        imported.add (module, other)
    problems.add staleProblems(imported, AllowedImports, "AllowedImports")
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block aggregateDocsSayWhatIsTrue:
    let arch = readFile(srcRoot.parentDir / "docs" / "architecture.md").replace("\n", " ")
    doAssert "exported by name only, their fields private" notin arch
    doAssert "Object types are exported by name with private fields" in arch
    doAssert "The tuple `Linked` and the five enums are whole." in arch
    doAssert "`core/state` passes on what `appstate` exports except" notin arch
    doAssert "It does not export the module itself" in arch
    doAssert "reads file memory: the records database, the reference archive" notin arch
    doAssert "The shot table's sort step writes to the sort in" in arch
    doAssert "imports `core/appstate` or a module of `core/reads/`" in arch
    let app = readFile(srcDir / "core" / "appstate.nim")
    doAssert "What a request handed to the store thread was for" in app
    doAssert "What a request handed to the store thread writes" notin app
    doAssert "the sink is read when the job ends, unless it was cancelled" in app
    doAssert "when the job ends done, not when cancelled" notin app
    doAssert "the shot log imports being read; each sink is read when its job ends" in app
    doAssert "jobs reading or writing a shot log" notin app
    doAssert "its sink is read when the job ends." notin app

  block appStateKeepsPreviewRequestsInTheirFlow:
    let app = readFile(srcDir / "core" / "appstate.nim")
    let routines = routineLengths(app).mapIt(it[0])
    doAssert "requestSurveyPreview" notin routines,
      "appstate must not declare requestSurveyPreview"
    doAssert "initialPreviewChoices" notin routines,
      "appstate must not declare initialPreviewChoices"

  block readsWriteNothing:
    var problems: seq[string] = @[]
    for (file, text) in sources:
      problems.add writeProblems(file, text)
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block readsTakeVarOnlyListed:
    let problems = varReadProblems(sources, VarReads)
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block readsAndFlowsStaySmall:
    var problems: seq[string] = @[]
    for (file, text) in sources:
      problems.add sizeProblems(file, text)
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block includedFilesAreScanned:
    const
      root = "/no/such/dir/a.nim"
      mid = "/no/such/dir/b.nim"
      leaf = "/no/such/dir/c.nim"
      longBody = "proc showPlot =\n" & "  x\n".repeat(26)
    doAssert includeNames("include b, c\n") == @["b", "c"]
    doAssert includeNames("include \"b.nim\"\n") == @["b.nim"]
    doAssert includeNames("when defined(x): include b\n") == @["b"], "when-include not read"
    doAssert includeNames("elif defined(x): include b\n") == @["b"], "when-include not read"
    doAssert includeNames("when defined(x):\n  include b\n") == @["b"]
    doAssert includeNames("# include b\nimport os\n") == @[]
    doAssert placeInclude("b", root) == mid
    doAssert placeInclude("std/os", root).len == 0
    doAssert placeInclude("pkg/x", root).len == 0
    var known = {mid: longBody}.toTable
    let direct = includedSources(root, "include b\nproc short = discard\n", known)
    doAssert direct.problems.len == 0, $direct.problems
    doAssert direct.files.anyIt(it[0] == mid), "included file not scanned"
    doAssert routineLengths(direct.files.filterIt(it[0] == mid)[0][1]) == @[("showPlot", 27)]
    known[mid] = "include c\n"
    known[leaf] = "proc nestedLong =\n" & "  x\n".repeat(26)
    let nested = includedSources(root, "include b\n", known)
    doAssert nested.problems.len == 0, $nested.problems
    doAssert nested.files.anyIt(it[0] == leaf), "nested include not scanned"
    known[mid] = "include c\n" & longBody
    known[leaf] = "include b\n"
    let cycled = includedSources(root, "include b\n", known)
    doAssert cycled.files.countIt(it[0] == mid) == 1, "included file scanned more than once"
    let missing = includedSources(root, "include gone\n", known)
    doAssert missing.problems.anyIt("cannot be placed" in it and "`gone`" in it),
      "unplaced include was not refused"
    let branched = includedSources(root, "when defined(x): include b\n", known)
    doAssert branched.files.anyIt(it[0] == mid), "when-include not read"

  block longRoutinesAreListed:
    let root = srcDir / "core" / "state.nim"
    let (parts, placeProblems) = includedSources(root, state, initTable[string, string]())
    var found: seq[(string, string, int)] = @[]
    for (path, text) in parts:
      let label = sourceLabel(path)
      for (name, length) in routineLengths(text):
        found.add (label, name, length)
    var
      stateFound: seq[(string, string, int)] = @[]
      otherFound: seq[(string, string, int)] = @[]
      stateListed: seq[(string, string, int)] = @[]
    for item in found:
      if item[0] == "core/state.nim": stateFound.add item
      else: otherFound.add item
    for (name, length) in LongRoutines:
      stateListed.add ("core/state.nim", name, length)
    var problems = placeProblems
    for problem in longRoutineProblems(stateFound, stateListed, MaxLines, "LongRoutines"):
      problems.add problem
    for problem in longRoutineProblems(otherFound, IncludedLong, MaxLines, "IncludedLong"):
      problems.add problem
    for problem in longRoutineProblems(flowRoutines(sources), FlowLong, MaxLines, "FlowLong"):
      problems.add problem
    doAssert problems.len == 0, "\n  " & problems.join("\n  ")

  block fieldCheckerCatchesViolations:
    const text = """
type
  Other = object
    stray: int

  AppState* = object
    ## doc
    log: MessageLog ## why: said
    a*, b: seq[tuple[job: JobId;
      label: string]]
      ## more: doc
# a comment in column 0
    crs: CrsState # trailing
    job: JobId = NoJob

  Later = object
    late: int
"""
    let fields = appStateFields(text)
    doAssert fields.mapIt(it.name) == @["log", "a", "b", "crs", "job"], $fields
    doAssert fields[^1].kind == "JobId", $fields
    let owned = [("one", "log a"), ("two", "b job")]
    doAssert fieldProblems(fields, owned, ["CrsState"]).len == 0
    let added = fieldProblems(fields, owned, [])
    doAssert added.len == 1 and "`crs: CrsState`" in added[0], $added
    let gone = fieldProblems(fields, [("one", "log a old"), ("two", "b job")], ["CrsState"])
    doAssert gone.len == 1 and "drop it from OwnerOf" in gone[0], $gone
    let moved = fieldProblems(fields, owned, ["CrsState", "JobId"])
    doAssert moved.len == 1 and "`job`" in moved[0], $moved # a feature's type now
    let twice = fieldProblems(fields, [("one", "log a"), ("two", "b job a")], ["CrsState"])
    doAssert twice == @["OwnerOf names `a` twice"], $twice
    doAssert declaredTypes("type One* = object\nconst\n  NotOne = 1\ntype\n  Two*[T] = object\n" &
      "    Three = 1\n  Four {.pure.} = enum\n") == @["One", "Two", "Four"]

  block unreadableFieldListIsRefused:
    const branched = """
  AppState* = object
    log: int
    when defined(x):
      extra: int
"""
    doAssert "cannot read a `when`/`case` field list" in unreadableFieldSplit(branched),
      "when/case field list was not refused"
    doAssert "has no `:`" in
      unreadableFieldSplit("  AppState* = object\n    hidden, # x: y\n      log: int\n"),
      "a field line with no `:` was not refused"
    doAssert unreadableFieldSplit("  AppState* = object\n    log: int\n").len == 0
    let typed = appStateFields("  AppState* = object\n    n: when defined(x): int else: float\n")
    doAssert typed.mapIt(it.name) == @["n"], $typed

  block openFieldCheckerCatchesViolations:
    const text = """
import std/tables
type
  Kind* = enum
    kA, kB
  Open* = object
    a*, b: int ## doc: x*
    c*,
      d*: string
    e* {.cursor.}: Table[int,
      string]
    case k*: Kind
    of kA:
      f*: int
    else: discard
  Hidden = ref object of RootObj
    g*: int
  Sealed*[T] = object ## exported by name only: no field of it is open
    i: T
    case j: bool
    of true:
      k: int
    else: discard

const
  NotAField = 1

type Alone* = object
  h*: int

proc p*(x: int) = discard
"""
    let found = exportedFields(text)
    doAssert found == @[("Open", "a"), ("Open", "c"), ("Open", "d"), ("Open", "e"),
      ("Open", "k"), ("Open", "f"), ("Hidden", "g"), ("Alone", "h")], $found
    let kinds = @[("x.T", "a"), ("x.T", "b")]
    doAssert openProblems(kinds, [("x.T", "a b")]).len == 0
    let added = openProblems(kinds, [("x.T", "a")])
    doAssert added.len == 1 and "exports a new field `b`" in added[0], $added
    let sealed = openProblems(kinds, [("x.T", "a b c")])
    doAssert sealed.len == 1 and "drop it from OpenFields" in sealed[0], $sealed
    doAssert scannedForOpenFields("core/appstate.nim")
    doAssert scannedForOpenFields("core/app/crsstate.nim")
    doAssert not scannedForOpenFields("core/state.nim")
    const pending = "type\n  Pending* = object\n    session*: int\n"
    var foundPending: seq[(string, string)] = @[]
    if scannedForOpenFields("core/appstate.nim"):
      for (kind, field) in exportedFields(pending):
        foundPending.add ("appstate." & kind, field)
    let starred = openProblems(foundPending, OpenFields)
    doAssert starred.anyIt("appstate.Pending" in it and "exports a new field `session`" in it),
      $starred

  block accessCheckerCatchesViolations:
    const peek = "import std/importutils\nprivateAccess(AppState)\n"
    for file in ["core/app/x.nim", "core/appstate.nim", "core/survey.nim", "ui/imgui/x.nim",
        "remote/x.nim", "../viewSEG.nim"]:
      doAssert accessProblems(file, peek).len == 1, file
    for file in ["core/state.nim", "core/reads/x.nim", "core/flows/x.nim"]:
      doAssert accessProblems(file, peek).len == 0, file
    doAssert accessProblems("ui/imgui/x.nim", "privateAccess(Pending)\n").len == 1
    doAssert usesPrivateAccess("AppState.private_Access\n")
    doAssert usesPrivateAccess("if c == '\"': privateAccess AppState\n")
    doAssert not usesPrivateAccess("# privateAccess(x)\nlet s = \"privateAccess\"  ## privateAccess\n")
    doAssert not usesPrivateAccess("PrivateAccess(x)\nmyprivateAccess(x)\n")
    doAssert accessProblems("ui/imgui/x.nim", "import ../../core/state {.all.}\n").len == 1
    doAssert accessProblems("core/app/x.nim", "from ../state {.all.} as s import y\n").len == 1
    doAssert accessProblems("remote/x.nim", "import ../core/[log, appstate {.all.}]\n").len == 1
    doAssert accessProblems("view/x.nim", "import viewSEG/core/state{.all}\n").len == 1
    doAssert accessProblems("view/x.nim",
      "import ../core/state\nimport ../core/log {.all.}\n## `{.all.}` on state\n").len == 0

  block includeCheckerCatchesViolations:
    let allowed = [("core/state.nim", "core/stateplots.nim")]
    doAssert includeProblems("core/state.nim", "include stateplots\n", allowed).len == 0
    doAssert includeProblems("core/state.nim", "include stateflows\n", allowed).len == 1
    doAssert includeProblems("core/survey.nim", "include stateplots\n", allowed).len == 1
    doAssert includeProblems("core/app/x.nim", "when defined(y): include z\n", allowed).len == 1
    let included = includedPaths("core/state.nim", "include stateplots\n")
    doAssert staleProblems(included, allowed, "AllowedIncludes").len == 0
    let stale = staleProblems([], allowed, "AllowedIncludes")
    doAssert stale.len == 1 and "from AllowedIncludes" in stale[0], "a stale pair was not named"

  block importCheckerCatchesViolations:
    const mods = ["core/app/x", "core/app/y", "core/app/z", "core/appstate", "core/state",
      "core/survey", "core/reads/a", "core/reads/b", "core/flows/a", "core/flows/b",
      "ui/x", "ui/imgui/app", "remote/x", "remote/tools"]
    func found(file, text: string): int =
      importProblems(file, text, mods, [("core/app/x", "core/app/z")]).len
    const app = "core/app/x"
    doAssert found(app, "import ../state\n") == 1
    doAssert found(app, "import ../state {.all.}\n") == 1
    doAssert found(app, "from ../state import AppState\n") == 1
    doAssert found(app, "import std/os, ../[command, state]\n") == 1
    doAssert found(app, "import\n  std/os,\n  ../state as s\n") == 1
    doAssert found(app, "import ../[command,\n  state]\n") == 1
    doAssert found(app, "when defined(linux): import ../state\n") == 1
    doAssert found(app, "include \"../state.nim\"\n") == 1
    doAssert found(app, "import viewSEG/core/state\n") == 1
    doAssert found(app, "import ../../ui/imgui/app\n") == 1
    doAssert found(app, "import ../../[remote/tools]\n") == 1
    doAssert found(app, "import y\n") == 1
    doAssert found(app, "from ./y import a, b\n") == 1
    doAssert found(app, "import ../app/y\n") == 1
    doAssert found(app, "import ../command as c, ../state\n") == 1
    doAssert found(app, "from ../state\n  import AppState\n") == 1
    doAssert found(app, "import ../appstate\nimport ../reads/a\nimport ../flows/b\n") == 3
    doAssert found(app, "import z\n") == 0 # the allowed pair
    doAssert found(app, "import ../command except state, y\nimport std/[os, strutils]\n" &
      "from ../session import state\nimport parseSEG\n# import ../state\n") == 0
    doAssert found("core/appstate", "import app/x, survey\n") == 0
    doAssert found("core/appstate",
      "import state\nimport reads/a, flows/b\nimport ../ui/x\n") == 4
    doAssert found("core/reads/a", "import ../appstate, ../app/x\n") == 0
    doAssert found("core/reads/a", "import b\n") == 1 # another read, not a listed pair
    doAssert importProblems("core/reads/a", "import b\n", mods,
      [("core/reads/a", "core/reads/b")]).len == 0
    doAssert found("core/reads/a", "import ../state, ../flows/b, ../../remote/x\n") == 3
    doAssert found("core/flows/a", "import ../appstate, ../reads/b, ../app/x\n") == 0
    doAssert found("core/flows/a", "import ../state\nimport b\n") == 2
    doAssert found("core/survey", "import state\n") == 0 # no layer of this rule
    # a library's name resolves beside the importer, where there is no such module
    doAssert found(app, "import processSEG/stack/binning\n") == 0, "a library was refused"
    doAssert found("core/flows/a", "import parseSEG\n") == 0, "a library was refused"
    doAssert doorProblems("ui/imgui/x", "import ../../core/appstate\n").len == 1
    doAssert doorProblems("ui/imgui/x", "import viewSEG/core/appstate\n").len == 1
    doAssert doorProblems("remote/x", "import ../core/appstate {.all.}\n").len == 1
    doAssert doorProblems("view/x", "from ../core/appstate import AppState\n").len == 1
    doAssert doorProblems("ui/imgui/x", "import ../../core/state\n").len == 0
    doAssert doorProblems("remote/prompts", "import ../core/reads/files\n").len == 1
    doAssert doorProblems("ui/imgui/x", "import viewSEG/core/reads/[panels, settings]\n").len == 2
    doAssert doorProblems("view/x", "from ../core/reads/later import y\n").len == 1
    doAssert doorProblems("ui/imgui/x", "import ../../core/flows/base\n").len == 1,
      "a window module imported a flow"
    doAssert doorProblems("remote/x", "import viewSEG/core/flows/[base, survey]\n").len == 2
    doAssert doorProblems("view/x", "from ../core/flows/later import y\n").len == 1
    doAssert doorProblems("core/state", "import flows/survey as flowSurvey\n").len == 0
    doAssert doorProblems("core/state", "import reads/files as readFiles\n").len == 0
    doAssert doorProblems("core/state", "import appstate\n").len == 0

  block exportCheckerCatchesViolations:
    doAssert exportProblems("core/state", "import appstate\nexport appstate\n").len == 1
    doAssert exportProblems("core/state", "export appstate except Pending,\n  Linked\n").len == 1
    doAssert exportProblems("core/state", "export command, appstate except Pending\n").len == 1
    doAssert exportProblems("core/state", "when true: export appstate\n").len == 1
    doAssert exportProblems("core/state", "export AppState, Notice,\n  findTrace\n").len == 0
    doAssert exportProblems("core/state",
      "export crsstate except placeOf\nimport appstate\n# export appstate\n").len == 0
    doAssert exportProblems("core/survey", "export appstate\n").len == 0
    doAssert exportProblems("core/state", "export reads/settings\n").len == 1
    doAssert exportProblems("core/state", "export reads/files except log\n").len == 1
    doAssert exportProblems("core/state",
      "import reads/panels as readPanels\nexport readPanels except log\n").len == 1
    doAssert exportProblems("core/state", "export reads/[settings, files]\n").len == 2
    doAssert exportProblems("core/state",
      "export readSettings.messagesFile, readFiles.recordsStatus\n").len == 0
    # a read module added later, by its path, its own name or the alias its import gives
    doAssert exportProblems("core/state", "export reads/later\n").len == 1
    doAssert exportProblems("core/state", "import reads/later\nexport later\n").len == 1
    doAssert exportProblems("core/state",
      "import reads/later as readLater\nexport readLater except x\n").len == 1
    doAssert exportProblems("core/state",
      "import reads/[later as readLater, more]\nexport more, readLater\n").len == 2
    doAssert exportProblems("core/state", "import reads/settings as readSettings\n" &
      "import settings\nexport settings\n").len == 0, "the aliased read is not `settings`"
    # a flow module, by its path, its own name or the alias its import gives
    doAssert exportProblems("core/state", "import flows/base\nexport base\n").len == 1,
      "a flow module was exported"
    doAssert exportProblems("core/state", "export flows/base except ignore\n").len == 1,
      "a flow module's path was exported"
    doAssert exportProblems("core/state",
      "import flows/survey as flowSurvey\nexport flowSurvey except x\n").len == 1,
      "a flow module was exported"
    doAssert exportProblems("core/state",
      "import flows/[base, survey as flowSurvey]\nexport flowSurvey, base\n").len == 2
    doAssert exportProblems("core/state",
      "import flows/base\nexport base.report, base.holdRef\n").len == 0
    doAssert exportProblems("core/state", "import flows/survey as flowSurvey\n" &
      "import survey\nexport survey\n").len == 0, "the aliased flow is not `survey`"
    doAssert exportProblems("core/state",
      "import app/shottable\nexport shottable except listed\n").len == 1,
      "shottable.listed is reachable through core/state"
    doAssert exportProblems("core/state",
      "import app/shottable\nexport shottable\n").len == 0
    doAssert exportProblems("core/state",
      "import app/shottable as shots\nexport shots except listed\n").len == 1
    doAssert exportProblems("core/state",
      "export vendormaps except sameMaps\n" &
      "export project except choicesFor, joinFile,\n  localProjectPath, relocateDataFolder\n" &
      "export jobcountsstate except JobCountRun\nexport crsstate except placeOf\n").len == 0
    doAssert exportProblems("core/state",
      "import app/crsstate\nexport crsstate except placeOf, label\n").len == 1,
      "allowing crsstate.placeOf also allowed crsstate.label"

  block writeCheckerCatchesViolations:
    proc found(text: string): int = writeProblems("core/reads/x.nim", text).len
    # the seven writers of the first move, as they read there
    doAssert found("  state.survey.holdGeometry(job, geometry)\n") == 1
    doAssert found("  state.holdRef(job, calls.join)\n") == 1
    doAssert found("  state.survey.keepJoin(joined)\n") == 1
    doAssert found("    state.mapCounts.noteClosed()\n") == 1
    doAssert found("    state.mapFold.follow(state.records, state.recordsStore, on)\n") == 1
    doAssert found("  syncMapFold(state, on)\n") == 1
    doAssert found("  sort.advanceTableSort(state.shotTable.view, state.shotTableMap, b)\n") == 1
    doAssert found("  th.send(StoreReq(kind: srCount))\nstate.jobs.submit(x)\n") == 2
    doAssert found("  state.hold_Ref(job, pin)\n") == 1 # Nim's other spellings
    # assignments and changing calls on the state, also after a colon
    doAssert found("  state.recordsRev = 3\n  state.x[k].y += 1\n") == 2
    doAssert found("  if state.mapCounts.isNil: state.mapCounts = MapCounts()\n") == 1
    doAssert found("  state.notices.add n\n  inc state.loads\n  incl(state.seen, k)\n") == 3
    doAssert found("  state.log.add(sevInfo, \"x\", \"y\")\n  state.treats.del path\n") == 2
    # reads: a comparison, a local or `result` changed, a field read, a caller's `var`
    doAssert found("  state.recordsRev == 3 and state.loads <= 2\n") == 0
    doAssert found("  result.add r.path\n  result.incl tpKind\n  inc k\n") == 0
    doAssert found("  var k = state.loads\n  let f = state.follow.indexOf(id)\n") == 0
    doAssert found("  var k = state.loads\n  q = traceQuery(s.file, 0)\n") == 0
    doAssert found("  ## state.x = 1 and holdRef(job) in a comment\nlet s = \"send(\"\n") == 0
    doAssert writeProblems("core/state.nim", "  state.survey.keepJoin(joined)\n").len == 0

  block varCheckerCatchesViolations:
    proc found(file, text: string; listed: openArray[(string, string, string)] = []): int =
      varReadProblems([(file: file, text: text)], listed).len
    const reads = "core/reads/x.nim"
    const writer = "proc showTreat*(state: AppState; e: var FileEntry) =\n  discard\n"
    const wrapped = "proc fill*(state: AppState;\n    more: seq[int];\n" &
      "    e: var FileEntry): bool =\n  discard\n"
    const own = [("core/reads/x.nim", "showTreat", "every caller passes a local")]
    doAssert found(reads, writer) == 1, "a writer of the showTreat shape passes"
    doAssert found(reads, wrapped) == 1, "a wrapped signature passes"
    doAssert found(reads, "func f(a: int; b: var seq[int]) = discard\n") == 1
    doAssert found(reads, writer, own) == 0, "a listed routine fails"
    doAssert found(reads, "proc quiet(state: AppState) =\n  var x = 1\n", own) == 1,
      "a list line whose routine is gone passes"
    doAssert found(reads, "proc showTreat*(state: AppState) =\n  discard\n", own) == 1
    doAssert found(reads, writer, [("core/reads/x.nim", "showTreat", "")]) == 1, "no reason"
    doAssert found("core/state.nim", writer) == 0, "only core/reads/ is scanned"
    doAssert found(reads, "proc a(x: int) =\n  var y: int\n  discard\n" &
      "# proc b(x: var int)\nlet s = \"proc c(x: var int)\"\n") == 0
    # a `var` return is outside the parameter parentheses, one line or wrapped
    doAssert found(reads, "proc context(): var ProjContext =\n  discard\n") == 0,
      "a var return type fails"
    doAssert found(reads, "proc foo(x: int): var int =\n  discard\n") == 0,
      "a var return beside parameters fails"
    doAssert found(reads, "proc fill*(state: AppState;\n    x: int): var bool =\n" &
      "  discard\n") == 0, "a wrapped var return fails"
    doAssert found(reads, "proc foo(x: var int): var int =\n  discard\n") == 1,
      "a var parameter beside a var return passes"
    # a backtick name is the text between the backticks; "" clears none of them
    const moved = "proc `=wasMoved`*(x: var int) =\n  discard\n"
    const both = moved & "proc `=destroy`*(x: var int) =\n  discard\n"
    let named = varReadProblems([(file: reads, text: moved)], [])
    doAssert named.len == 1 and "=wasMoved" in named[0], "a backtick name is read empty"
    doAssert found(reads, moved, [("core/reads/x.nim", "=wasMoved",
      "every caller passes a local")]) == 0,
      "a backtick name listed by its real name fails"
    let cleared = varReadProblems([(file: reads, text: both)],
      [("core/reads/x.nim", "", "a local")])
    doAssert "=wasMoved" in cleared.join("\n") and "=destroy" in cleared.join("\n"),
      "an empty name clears a backtick routine"

  block sizeCheckerCatchesViolations:
    let most = "x\n".repeat(MaxFileLines)
    for file in ["core/reads/a.nim", "core/flows/a.nim"]:
      doAssert sizeProblems(file, most).len == 0, file
      doAssert sizeProblems(file, most & "x").len == 1, file
    doAssert sizeProblems("core/state.nim", most & "x\n").len == 0

  block flowCheckerCatchesViolations:
    let long = "proc takeAll(state: var AppState) =\n" & "  x\n".repeat(MaxLines - 1)
    let found = flowRoutines([("core/flows/x.nim", long), ("core/reads/x.nim", long),
      ("core/state.nim", long), ("core/flowsx.nim", long)])
    doAssert found == @[("core/flows/x.nim", "takeAll", MaxLines)],
      "a flow's long routine was not measured: " & $found
    let unlisted = longRoutineProblems(found, [], MaxLines, "FlowLong")
    doAssert unlisted.len == 1 and "`takeAll` of core/flows/x.nim" in unlisted[0] and
      "FlowLong says nothing" in unlisted[0], $unlisted
    doAssert longRoutineProblems(found, [("core/flows/x.nim", "takeAll", MaxLines)], MaxLines,
      "FlowLong").len == 0

  block routineCheckerCatchesViolations:
    const text = "proc a*(x: int) =\n  discard\n\n  discard\n# note\n  discard\n\n# after\n" &
      "func b[T](x: T) = discard\nconst C = 1\ntemplate c: untyped =\n  1\n" &
      "iterator d(): int =\n  yield 1\nmethod e() =\n  discard\n" &
      "converter f(x: int): float = 1\nmacro g() = discard\n"
    let found = routineLengths(text)
    doAssert found == @[("a", 6), ("b", 1), ("c", 2), ("d", 2), ("e", 2), ("f", 1),
      ("g", 1)], $found
    doAssert routineProblems(found, [("a", 6)], 3).len == 0
    let exact = routineLengths("proc exact =\n" & "  x\n".repeat(59))
    doAssert exact == @[("exact", 60)], $exact
    let atLimit = routineProblems(exact, [], 60)
    doAssert atLimit.len == 1 and "`exact`" in atLimit[0], $atLimit
    doAssert routineProblems(exact, [], 61).len == 0
    doAssert routineProblems(found, [], 6).len == 1 # exactly the limit is listed
    doAssert "says nothing" in routineProblems(found, [], 5)[0]
    doAssert "says 5" in routineProblems(found, [("a", 5)], 3)[0] # grew
    doAssert "says 7" in routineProblems(found, [("a", 7)], 3)[0] # shorter
    let gone = routineProblems(found, [("a", 6), ("e", 30)], 3)
    doAssert gone.len == 1 and "drop it" in gone[0], $gone
    doAssert routineProblems([("o", 30), ("o", 40)], [("o", 40), ("o", 30)], 25).len == 0
    doAssert routineProblems([("o", 30), ("o", 40)], [("o", 40)], 25).len == 1

  block routineUnderWhenIsMeasured:
    # A routine not in column 0 because it stands under a top-level when (or else/elif of
    # one) is measured. One nested in another routine, or only inside a when condition, is not.
    const text = """
when defined(windows):
  proc underWhen =
    discard

    discard
elif defined(posix):
  template underElif: untyped =
    1
else:
  func underElse = discard
when defined(x):
  proc outer =
    proc nested =
      discard
    discard
  when defined(y):
    iterator underNested(): int =
      yield 1
  {.push.}
  proc afterPragma =
    discard
  {.pop.}
proc stillTop =
  discard
when defined(z) and
    defined(z):
  proc afterHeader =
    discard
when compiles(
    proc notARoutine() = discard):
  discard
"""
    let found = routineLengths(text)
    doAssert found == @[("underWhen", 4), ("underElif", 2), ("underElse", 1), ("outer", 4),
      ("underNested", 2), ("afterPragma", 2), ("stillTop", 2), ("afterHeader", 2)], $found
    let long = "when defined(windows):\n  proc hidden =\n" & "    x\n".repeat(60)
    let listed = routineProblems(routineLengths(long), [], 60)
    doAssert listed.len == 1 and "`hidden`" in listed[0], $listed
    let inner = "proc outer =\n  when defined(windows):\n    proc hidden =\n" &
      "      x\n".repeat(60)
    let innerProblems = routineProblems(routineLengths(inner), [], 60)
    doAssert innerProblems.len == 1 and "`outer`" in innerProblems[0], $innerProblems
    let innerElse = "proc outer =\n  when defined(windows):\n    discard\n  else:\n" &
      "    proc hidden =\n" & "      x\n".repeat(60)
    let elseProblems = routineProblems(routineLengths(innerElse), [], 60)
    doAssert elseProblems.len == 1 and "`outer`" in elseProblems[0], $elseProblems

when isMainModule:
  main()
