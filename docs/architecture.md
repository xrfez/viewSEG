# viewSEG architecture

The GUI toolkit is Dear ImGui (docking branch) with ImPlot, through
[imguin](https://github.com/dinau/imguin), on SDL3 with OpenGL 3. The program is laid out so
that the toolkit can be replaced later by rewriting one directory. See `ui-toolkits.md` for
why this toolkit was chosen.

## Layers

Dependencies point down only. `tests/tlayers.nim` enforces the rules by reading the imports.

```
src/viewSEG.nim               entry point: picks the frontend (-d:frontend=imgui, the default)
src/viewSEG/ui/imgui/         THE ONLY CODE THAT KNOWS IMGUI, IMPLOT OR SDL
        │  (a future ui/<toolkit>/ replaces this directory)
        ├──────────────────▶ src/viewSEG/remote/   agent control: an MCP server on a thread
        │                                           of its own; posts Commands, answers from
        │                                           the state at frame boundaries (core only)
        ▼
src/viewSEG/gpu/              GPU resources for OpenGL frontends: float32 textures,
        │                     the density and wiggle shaders, the plot's image,
        │                     the map's points
        ▼
src/viewSEG/view/             view models: what each panel shows, toolkit-neutral
        ▼
src/viewSEG/core/             application state, commands, jobs, kernels; no UI, no OS windows
        ▼
parseSEG, processSEG, parseSSDAT, parseSSVIB, nimJPEGio, nimDeflate, nimPDFio
                              (deps/, locked in atlas.lock; the maintainers' container bind-mounts
                              parseSEG and processSEG)

src/viewSEG/platform/         OS integration that needs raw OS APIs (Windows resources,
                              window chrome, config paths); used by the frontend
```

A window start (`caRun` in `src/viewSEG.nim`) takes the lock `lockFile` already uses (`ui/imgui/startup.claimInstance`),
waiting not at all, on `instance.lock` in the user's data folder (`platform/paths.configDir`,
where the database lives, and not a project's `.lock`) and holds it until the process ends,
or, when a project change ends the run, until its quit is done: then `releaseInstance` lets
it go, and the new copy is started (`ui/imgui/app.startAgain`, `platform/newcopy`).
A second start on that folder says viewSEG is already running and ends, in the same message
box as a start that cannot open a window, and on stderr. `--version`, `--paths`, `--help`,
`--coords-check`, `--mcp-stdio` and `--mcp-call` do not take the lock. A lock that cannot
be taken for a reason other than another copy holding it does not stop the start.

| Layer | Owns | Must not import |
|---|---|---|
| `core` | `AppState` (open files, panels and their layers, the selection, the message log, the survey: where sources and receivers are, with a spatial index), `Command`s (each user intent as data), jobs in three lanes (prefetch through parseSEG's `Prefetcher`, processing through processSEG plans and its pool; results posted to a main-thread inbox), thread guards and the frame watchdog, kernels (colour maps, decimation, picking, cursor readout), map maths (tiles, projections, hit-testing) | `ui`, `gpu`, `platform`, any toolkit, SDL, OpenGL |
| `view` | View models such as `PanelView`, `TableModel`, `TreeModel`, `PlotSeries` and the map's `MapLayerView`. Each has plain-Nim geometry (`Vec2`, `Rect`, `Rgba`) and a `revision` counter that bumps on change | `ui`, `gpu`, `platform`, any toolkit |
| `gpu` | OpenGL 3 objects behind small procs: upload a sample tile as `R32F` textures (`textures`), the density shader and its colour-map LUT (`density`), the wiggle shader (`wiggle`), the plot's image that draws a panel's tiles with them (`plotimage`), the pictures under the map, drawn as textured triangles in pieces with premultiplied blending (`mapunderlay`), and the map's image of the survey's points (`mappoints`). It loads the GL functions it needs itself (`gpu/gl`), through a loader the frontend passes in (`SDL_GL_GetProcAddress`), so it imports no GL binding package | `ui`, any toolkit (OpenGL itself is allowed) |
| `platform` | `winres` (compile-time manifest, icon, version info), window chrome (`chrome`: DWM attributes and icons on a native window handle), the tray's cleanup on a handled fatal signal (`trayguard`), Windows fatal error reporting (`crashfile`, with a fault's one line from `faultline` and its crash dump from `crashdump`), config paths, free space of the drive a folder is on (`diskspace`: Linux and Windows; a folder that does not exist yet is answered from its nearest existing parent), the start of a new copy of the program that outlives this one (`newcopy`: a project change), and whatever else needs raw OS APIs. Services the windowing library already has (SDL3: file dialogs, system theme, tray) are wrapped in `ui/<toolkit>/shell` instead, because only `ui` may import SDL | `ui`, `core`, any toolkit |
| `remote` | Agent control (below, "Agent control"): the Model Context Protocol subset, the server thread and its socket, the tools, the command schema made from `Command`, and the stdio bridge an MCP client starts. A front end beside the windows: it reads `AppState` and posts `Command`s, on the UI thread, when the frontend calls it once per frame | `ui`, `gpu`, `view`, `platform`, any toolkit |
| `ui/imgui` | The frame loop, docking layout and viewports, widgets that draw view models, input → `Command`, and `settingswindow` (the Units choice and other settings), `stationmovemenu` (the plot menu for a receiver station's moves), `listkeys` (keyboard navigation for the Files and Records lists), and `shell` (SDL3's file dialog, system theme and tray; results come back as inbox messages), `startup` (the start-up steps, the message of a failed one and its log, the claim on the data folder), `mainwindow` (creating the main window and filling a screen), `lookstate` (the theme in use, its preview from Window > Theme, its fonts and the display scale, in a `Look` that keeps its fields to itself), `siminput` (the keys, pointer, wheel, text and dropped files a GUI test queues on a frame, handed to SDL one button change a frame, in a `SimInput` that keeps its fields to itself) and `layoutflow` (the docking layout, Save layout, and bringing windows back onto a screen, in a `LayoutFlow` that keeps its fields to itself), `trayflow` (the tray icon, why it could not be shown, and the main window hidden in the tray, in a `TrayFlow` that keeps its fields to itself), `notices` (the notices of ended jobs on screen, in a `Notices` that keeps its fields to itself) and `dropzone` (the paths of a drop, where the drag was seen, its hint, and opening it or adding its GeoTIFF files to the map, in a `DropZone` that keeps its fields to itself), `uistate` (`Ui`, the frontend's state between frames, with its fields public because in the program only `app`, `uievents` and `uicontent` import it; each part it holds keeps its own fields private), `quitflow` (the quit question and the reason logged once when the quit goes ahead), `uievents` (what a menu action, a shell event, a quit, the agent-control switch and Window > Draw less often when idle do to the `Ui`) and `uicontent` (what one frame of the main window draws: the menu, the toolbar, each docked window that is shown, a floating window, a modal, the Aux window and the status line); starts agent control and gives it the screenshot and the drawn view | (top layer) |

`core/appstate.nim` owns `AppState`, the types its fields need, and the lookups `shownFile`,
`findPanel`, `findSession`, `findTrace` and `inProject`. Object types are exported by name
with private fields, and `core/state` opens each with `privateAccess`. `Notice`,
`ProjectState` and `MemoryList` keep the exported fields they had, and `AppState` keeps
the fields it already exported. The tuple `Linked` and the five enums are whole.
`core/state` passes on, by a list of names, what ui/, remote/ and view/ named before: `AppState`,
`Notice`, `ProjectState`, `VendorState`, `MemoryList`, the enums `SurveyRestore` and
`RecordState` with their values, and the five lookups. It does not export the module itself,
so neither a type that was private nor `appstate.X` can be named through it.
`core/state` also passes on `core/statewalk`: `fields` and `fieldPairs` of a state type stop the
build with a sentence, because a walk reads every private field with no access line; the parts
are read through their named reads. The state types are one list in that module: `AppState` and
each type declared in `appstate.nim` or under `core/app/` that `AppState` holds in a field,
directly or behind a reference (for a `ref object` part the walk of `x[]` is refused), and not
a tuple, which the check skips on purpose because its fields are public. A generic object of
that set (`Overlay[T]`) is one mark for every instantiation, the same four walks. The check
also skips, on purpose, a distinct, an enum, a plain value, and a seq or Table of a part (the
documented miss).
`tests/tstatewalk.nim` has the compiler read `AppState`'s fields and fails for a part of that set
nobody marked, and names it, a generic part included (one held through a generic alias is not seen). Five things are not caught: a type the
state holds in a list or a table; a general
core type a read hands out (the survey, the log, the jobs, the selection); anything a step
further down, such as the type of a part's own field; a walk spelled `system.fieldPairs` on
purpose; and a generic helper (`==`, `$`, a converter) that the core already instantiated for
that type, because the instance is reused.
`core/app/lifecycle.nim` decides a project's life: a project change as a new start
(`Relaunch`, the command line the new copy is given), the question asked while ordered
writing work runs (`LeaveAsk`), the default project and what waits while a
project is opening (`ProjectGap`; `apply` is the door), and a survey close or
open held until survey work ends
(`SurveyLeave`). Pure decisions take facts and return enum choices for their callers.
`commandDisposition` says whether `apply` carries a command
out, keeps it waiting for the project being opened or refuses it (after the survey
refusal, which comes first), and `closeDisposition` says what Close project does, which
`core/flows/project`'s `closeProject` carries out once the leave question has let a
leaving close go on. The project flow uses `projectOpenRequest` to choose whether to inspect,
make or open a project. `inspectionReply` and `startupReply` handle their respective replies.
`openArrival` checks for stale or deferred replies before `openOutcome` selects how to settle
the open. `openFailure` gives default fallback priority over retaining a refusal alone.
`openJobEnd` keeps deferred replies pending and distinguishes failure from cancellation.
For a local close or successful open, `switchDisposition` decides which session to clear,
what to carry and whether to adopt the user records store. The decisions stay inside core.
It imports no other `core/app` module. `core/app/relaunch`,
`core/app/leaveask` and `core/app/defaultproject` pass on their entry points.
Each exposes only the `turn` or `dir` overloads for its own state type.
`core/app/surveywork` exposes the survey leave operations from `lifecycle`.
Reopen asks the database for the held survey. Update checks only changed originals
for conflicting relation files.
`core/reads/` holds routines that only read: they post nothing, start nothing and change
nothing that outlives the call (a `var` parameter they fill is the caller's). A per-thread
diagnostic counter that only tests read is not state a read must leave alone. The pins that
keep a job's survey and refs alive write, so they are in `core/flows/base.nim`. The holds made
of them, the kept join and the map copies kept in step with the records thread are also
writes: `holdShotCalls`, `keepJoin` and `holdSurvey` are in `core/flows/survey.nim` and
`core/state` passes on `keepJoin` and `holdSurvey`. The shot table's sort step writes to the sort in
`core/flows/shotlog.nim`.
`core/reads/settings.nim` reads the log and settings file paths, themes, layouts and the window
book, the arrangement, the item threads, and whether each saved document is due or saving.
It also reads whether a command keeps or stores what is saved, what an agent below keep
is told, which layers hold O records and how to recognise a generated O layer. It reads
the live, kept and default settings, along with the sensors, output catalogs and vibrator
QC profile and weights in effect.
`core/reads/traceedits.nim` assembles the edit rows used by Headers > Trace > Edits and
by the agent's named Headers read. It reads file edits, rule marks and station moves,
and lists stored pick marks from the panel's cache and the current auxiliary marks.
The plot and the picks table show whether a pick mark is stale. A line explains gaps
when the overlay is off, no panel shows the file, or the marks read is pending or
unavailable. Another line names the exclusive work holding back index-dependent rows.
`core/reads/files.nim` reads file memory as the windows show it: the records database (its
status, path and access, whether an import or a backup runs, what is not written yet), the
list sync, the reference archive, correlation and the reference index ask, the open refusals,
remembered files, treats and their pending parts, the folder copy's words, and a path made
canonical, including whether it names a seismic file already open or listed. It also reads
which gather a trace is in, the record a trace belongs to, the pilot a rule takes from a
record, and the edits of the file at a path; and what a panel's gather leaves out: the trace
rules in effect, the traces a panel shows, the effective edits kept for it, the killed traces
and those the record's template does not list (`hiddenOf`), and whether a trace is killed
or reversed by the file's own edit or by a rule; and whether the shown file's facts, read
whole, tell a row of Files its kind and trace order (`openTells`); and the edits of a trace
(the file's own and a rule's), the own filters and time shifts a plot says it shows, and a copy
of the edits for a worker (`editsSnapshot`). Whenever the read ended
before the probe did (also before the folder was listed), `takeKinds` uses those facts to fill
the row and cache when the probe answers. The user's **Treat as** choices still take precedence,
including when reading the shown file's recording facts (`recordingFacts`).
`core/reads/panels.nim` reads what a window names of the log, selection, compare slots,
spectra, inspector, panels, sessions, jobs, file list, survey, map and notices, the project
and its survey, the QC limits in effect, the shot table, its imports and the shot follow
queries, joins and their units, own headers, spreads, shots, record QC and first breaks,
whether a plot keeps the record's template, and the length and
offset units a survey layer, a break and a station move are shown in. It also reads which
first-break result a record panel shows, whether that panel's drive is slow, the break view
those picks are shown as, the picks as that panel's overlay shows them (`shownBreaks`),
and whether that view is cached (`shownBreaksKept`). Both `breakOffsetUnit` overloads read
the offset unit here. `surveyPositionUnit` gives receiver gathers and first breaks the unit of
the joined positions or survey layers, including angles. `SurveyStatus`, `surveyStatus` and `surveyStatuses` say what the
survey did for a trace of a matched file.
It also holds what a panel or the Files and Headers windows wait for when a drive does not
answer (`WaitKind`, `Waiting`, `waiting`, `headersWait`, `listingWait`, `words`), a panel's
window title (`windowTitle`), its tiles (`tiles`, `sorting`), how long the folder watch took
(`watchLook`) and the file a panel lets go of for another program (`reopening`).
`core/reads/helpers.nim` turns a count into words, says whether a number is finite and
above zero, and says what of the survey files named to a join is on the map.
`core/reads/linking.nim` reads a trace's survey keys and station words, why a hovered point
is not lit on the map, and a pipeline's steps as text.
`core/reads/spectra.nim` reads spectrum windows, the filters a plot shows, the traces a
following spectrum is of and how they are spread over it, and the edit keys a spectrum is
asked again for.
`core/reads/survey.nim` reads what the survey, its joins and the map show: derived receivers,
relations, spreads, copies and places, vendor folders, the leave ask, first-break filters,
the keys an open file holds, whether a survey import is under way, the coordinate system
the map is in, and the station moves that position one receiver station (`movesAppliedTo`).
It also reads the survey header checks, unit and CRS choices and catalog, underlays,
and the join and survey import reports.
`core/reads/project.nim` reads what a project window shows of the open project and of how
this run was started: the records page, relaunch, grid folders, output catalogs, own
position, and whether the project can be written. It also reads shot-log SPS export
status and results, the slice by shot log's status (`cutRunning`, `cutOutcome`, `cutWritten`),
and whether recording facts or vendor fields are being read.
Plot and vibrator reads of a file's map are in `core/flows/plots.nim`, not in `core/reads/`:
`core/reads/` and `core/flows/` are scanned as UI-thread code, and that scan forbids a map
read but the ones it lists (`MapReadsOnUi` in `tests/tfilesystem.nim`). A `traceKeys` of one
index is the cached keys, not a map read; the sample interval comes with those keys (the
open job collects it), and where the keys hold none it is unknown: the UI thread does not
read it from the file.
`core/state` passes each of those names on by a list, as it does for `appstate`, and does not export the read module itself.

`core/references.nim` is the reference archive's file and index code. Its values (the index
entries, the requests and answers of a window's store, read and generate, and the lookups
`findId` and `findName`) are in `core/references/refmodel.nim`, which `core/references`
re-exports by name, so every importer names what it named before.
The archive's words (labels, lengths, intervals and the record-reference rule's descriptions
and checks) are in `core/references/refwords.nim`, above `refmodel`; `core/references`
re-exports them too, except `numberText`.
The waveforms (stored spans, trace cuts, tapers, the check of a generated sweep and its
samples) are in `core/references/waveforms.nim`, above `refwords`; `core/references` re-exports them.
The preview (the envelope and band a plot draws, the spectrum, and the assembly of a Generate
preview) is in `core/references/preview.nim`, above `waveforms`; `core/references` re-exports it.
The index document (the entries as text of the program's document format, and back) is in
`core/references/indexdoc.nim`, above `refmodel`; `core/references` calls it and exports none of it.

`core/analysis.nim` holds the signal-analysis computations. The plot model (the views, the settings, the vibrator roles and polarity choices,
and the result a computation fills, with what that result is of, `PlotPick`, which a window sends
with its request and words alone read) is in `core/analysis/plotmodel.nim`; `core/analysis`
re-exports every name there by list, so every importer names what it named before. The
setting ranges and `settingProblem` (a set of settings judged against them) are in
`core/analysis/plotranges.nim`, and the analysis window's type and its names (`AnalysisWindow`,
`viewName`, `label`, `title`, `freePlotId`) in `core/analysis/plotnames.nim`, both above
`plotmodel`; the target force of a vibrator window and the 100 % force set from its sweep
(`givenTarget`, `settleHundred`) are in `core/analysis/vibtarget.nim`, below
`plotnames`; `core/analysis` re-exports them too.

`core/flows/` holds the writers that several parts of `core/state` share or that tie parts of
the state together. A flow imports `core/appstate`, the reads, `core/app` and the modules
below them, never `core/state`.
`core/flows/base.nim` holds the writers every area uses: the disk thread and the closer
thread, each started when first needed; a write handed to the records store, with what it
was for; the log line of an ignored command, and the refusals that write it (an agent below
the level a command needs, a write over a seismic file, a job-count commit that is running;
`jobCountCommitRefusal` reads that last reason, beside `busyJobCounts`);
a list of problems logged; the settings in effect and those kept; an edit made on what is in
effect and on what a save writes, with the step kept for undo; a path of the file list that
could not be shown; the pins that keep a job's survey and refs alive; and the edits a
remembered file may have that nothing proves are its own, said and listed once (`offer`,
which the file memory and the survey flow both call). It also holds a record shown: `show`
points a panel at a gather of an open file, `newSource` tells the panel's reader what to read
now (`reader` starts it when first needed), `gatherSource` makes what it is told, there and
where a paused reader takes its file again, `followAux` keeps the Aux window's panel on the
Seismic window's record, and `templatePending` says whether a panel waits for the template
check before it is read. That one is a read, here because it reads both the template's
traces (`core/reads/files`) and whether a template is there (`core/reads/survey`), and a read
imports no other read. Three writers the survey's join shares with code that stays in
`core/state` are in `base` too: `followMap` (the map's limits follow the survey and the
underlays that are drawn), `enqueueMoves` (an open file queued to take the project's station
moves) and `putMoveBases` (the receiver fields a station move replaced, remembered for an
open file). The close cluster is in `base` too: `closeSession` (takes an open file out of
every view, asks the jobs that use it to cancel, except a protected job, a wanted reopen kept
by `keepLayers`, and a move's job or a join that works for a file still open, and queues its
close; what station moves replaced in a raw file, and what a running join does to its keys, go
to a correlated view left on them), `dropMoveBases` (the receiver
fields remembered for it), `choose` (the file the main panel shows), `watchOpen` (tells the
folder's watch which files are open) and `folderWatch` (the watch, started when first needed).
Its templates `change` and `commitKept` expand in `core/state`. `core/state` passes on
`report`, `holdGeometry` and `holdRef`, and no other name of the module: the show group, those
three writers and the close cluster were private to `core/state`; it keeps a private
`folderWatch` of its own that calls the one in `base`. `report` is called by
window and agent code (`ui/imgui/app`, `ui/imgui/lookstate`, `ui/imgui/crschooser`,
`remote/control`) and by `core/agentask`. `holdGeometry` is called by `core/qualityjobs`
and by tests, through `core/state`. `holdRef` is called by `ui/imgui/vibfolderwindow`,
`ui/imgui/outputwindow` and `ui/imgui/outbinary`, and through `core/state` by `core/qualityjobs`, `core/reportrun` and tests.
`core/flows/survey.nim` holds the survey's load side and its join, above `base`, which it
imports (one pair of flows the guard lets through). The load side: a survey file loaded
on a job and its layer taken
in (`loadSurvey`, `takeSurvey`, `loaded`), with the window book's size and tick for it; an
open file's positions read; the O records derived from X records and an open file's records
checked against the survey (`derivedFor`, `checkRecords`). Project imports and updates
run through `startHeldImport`. `applyCmdUpdateSurvey` writes an update refusal: a plain
warning when two relation files are named, an ignored command otherwise.
`surveyUpdateRefusal` reads that reason beside it. The records database supplies the held
files and counts
together (`adoptHeld`) and the map and match geometry on reopen (`restoreSurvey`).
The module also ends imports (`finishImport`), handles the unload and units commands
and marks the project document for saving (`projectChanged`).
The module also holds the project's restore and follow: the survey restored from the records
database (`takeRestored`, which installs the geometry before the open files are queued to be
matched and gets the clearing of old joins from `core/state` as a parameter, since that
reopens files), the match of a file opened in a project to the project's survey
(`startAutoJoin`, reading the project's own geometry, started by `followProject`), the look
at the survey originals and at the project's folders (`lookAtOriginals`, `lookAgain`,
`reviewOriginals`) and the draining of the queue when the survey will not be matched
(`drainProjectMoves`).
It also keeps the join the trace quality scans use (`qualityJoin`, made once for each
`qualityJoinKey` and kept by `keepJoin`), pins the project's survey for a job (`holdSurvey`) and
holds and names what a shot-table write's worker reads (`holdShotCalls`, `shotCallSource`).
The join key includes the project revision when a project is open. Otherwise it includes
the station moves revision so the next scan picks up moved receivers.
`keepJoin`, `qualityJoin` and `holdSurvey` are still called through `core/state`.
The join: `startJoin` (and the join command, `applyCmdJoin`) starts an import for an open
file, or for the map alone when none is open, and refuses a survey file known to give
latitude and longitude and to name no datum; `takeJoinPlan` takes its plan and, when a trace's keys or a station move change the
file, pauses the readers of the panels that show it and starts the job that has the file to
itself; `takeJoined` takes that job's result; `endJoin` ends it: the readers resume, and a
cancelled or failed import takes its layers off the map again. The station moves in effect,
which the plan reads, are a read of `core/reads/survey` (`stationMoves`) that `core/state`
passes on as before.
`core/state` imports the module as
`flowSurvey`, since `core/survey` and `core/reads/survey` have the same name, and passes on
none of its names: each was private to `core/state`, so no window, agent or view code named
one. Of the survey, `core/state` still holds `clearSurvey` with `dropKeys` (a cleared survey
reopens the open files without their keys, so both go with the code that opens files); the
match made again when a file is opened again (`carryOver`, which calls `startJoin`); and the call of
`endJoin` when a join's job ends (`onFinished`). The station-move job, with the readers it
pauses and resumes, is not the join's and stays there as well.
`core/flows/project.nim` holds the project open cycle, the project's saves and its leave
routine, above `base`, `files`, `survey`, `records`, `geometry` and `plots`.
It opens or makes a project (`openProject`, `newProject`), opens or makes the default
(`openDefault`), says why an open failed (`openFailed`), and starts the project a run
opens (`openStartupProject`). It sets the folder the default lives in (`keepDefaultProjectIn`)
and says whether a leave must be asked (`askBeforeLeaving`, `holdsLeave`). `closeProject`
leaves for the default project. `projectCloseRefusal` reads why an agent's Close would be
refused while work writes, beside that writer. `core/state` imports
it as `flowProject` and passes on only `askBeforeLeaving`, `keepDefaultProjectIn`,
`openStartupProject`, `takeWindows`, `SaveRetry`, `refreshFolderCopy`, `relaunchOnProjectChange`,
`replyBeforeOpen`, `finishOpenReply` and `cancelOpenCheck`, which a window or the remote control
already named. The saves hand the settings, the window layout and the project's document to the disk
thread (`saveSettings`, `saveArrangement`, `saveProject`) and take the outcome of each
(`takeSaved`, retried after `SaveRetry`); the folder copy offer (`askFolderCopy`,
`takeFolderCopy`) and the window book taken at a start or an open (`takeWindows`) are there too.
`leaveProject` cancels shot-log writes, queues the saves, clears the session, hands over
pending edits and queues the lock release, then restores the user state and reloads the
reference archive (`loadReferences`). `handOverSession` adopts the user records store on a
local close (`switchDisposition` swUserRecords).
`core/state`'s shutdown uses `core/inboxshutdown` to drain unread open replies and arm
lock release for replies posted by workers that outlive shutdown. Shutdown reposts the
unread replies to release their locks. The inbox exposed through `core/state` offers the
ordinary frame drain.
`core/state` supplies the join cleanup (`dropOldJoins`) for the leave and the open. On a
completed open, `takeOpened` passes the switch decision to `adoptProject`, which captures
correlation marks before leaving the old project. Creating the first project keeps the open
files and carries station moves, trace rules and sensors. Opening an existing project instead
clears the session and reports the discarded lists. Only a non-default project updates the
recent projects and last project. The flow binds
the new records store before requesting survey restore, starts the data-folder listing, checks
which open files need their correlation marks refreshed, and loads underlays last. `takeProject`
handles inspection replies separately from open replies and passes survey restore replies to the
survey flow. `endProjectWork` settles project jobs that ended without clearing their request and
keeps a deferred open pending. The flow also reads the vendor header maps (`reloadVendorMaps`),
takes a data folder added, removed or moved (`projectFolder`), and holds the relaunch switch
and the reply to a checked Open
(`relaunchOnProjectChange`, `replyBeforeOpen`, `finishOpenReply`, `cancelOpenCheck`).
While no project is open and one is being opened, `apply` waits for every command.
A window command waits and runs once that
open is answered; an agent is answered "the project is opening" and is not queued. A
cancel or a remove still runs, so the open can be stopped.

`core/flows/panelviews.nim` holds the seismic panels' views, above `base`, which it imports.
A panel's tiles are asked of its reader when its view, samples or order change
(`requestView`, `refetch`, `resample`, `reorder`), and the pages around its record when what
they show changed (`refreshAround`). The same flow updates hidden traces (`followHidden`),
records tile read times (`timeRead`), sets Fixed and Float gain levels (`settleGain`) and
reports physical unit conversions (`noteScales`). It holds or releases the FFT cursor
(`holdCursor`), steps the selection in display order, scrolling the plot as needed
(`stepTrace`), and finds a panel and an open file by id (`panel`, `session`). `core/state`
imports it and passes on those two, the geophone words and the Float gain sample limit.

`core/flows/fftwindows.nim` holds the FFT windows, above `base`, which it imports. They are
asked of the spectrum reader, opened, shown, followed, closed and answered (`openSpectrum` to
`takeSpectrum`); the live one follows the main panel (`followLive`). `core/state` imports it
and passes on none of its names.

`core/flows/plots.nim` holds the analysis windows (New plot), above `base` and `fftwindows`,
which it imports, and `survey`, whose `projectChanged` it calls when a vibrator plot's roles or
weights kept in the project change. It also restores a project's plot windows, FFT and analysis
alike (`restoreProjectPlots`, `attachRestoredPlots`). The analysis windows are read (`plots`, `findPlot`, `plotsWaiting`), with
their file reference and vibrator words (`hasFileReference`, `vibReferencePlace`,
`vibRefWords`, `vibratorOf`, `vibProfileOf`); a window is opened, asked of the analysis
reader, shown, answered and closed (`plotsCanOpen`, `openPlot`, `askPlot`, `showPlot`,
`takeAnalysis`, `closePlot`), a vibrator plot's roles and weights are kept and said
(`codeRoles`, `vibWeights`, `vibRolesLine`), and each window follows the plot it came from
(`followPlots`, which calls `fftwindows.followSpectra`), with the files that keeps open said and let go
(`filesHeldByFollow`, `releaseFollowed`). `core/state` imports it as `flowPlots` and passes on
the names it exported before, except `MaxPlotTraces` and `MaxVibratorTraces`: those reads,
words, roles and weights.

`core/flows/files.nim` chooses how to open a file and which signature files form a pair.
It calls `base` to show a record and close unused files, and asks `plots` whether an analysis
window still needs a file. It starts correlation with the chosen reference, shows the derived
view while keeping the original open, and requests recording facts for the Files panel and
the cut dialog. It also checks whether survey work can start (`surveyWorkRefusal` reads the reason, beside
`refuseSurveyWork` which writes the warning), identifies files against the
records database, mirrors source edits into receiver and CMP gathers, and schedules time reads
after a leap-second change. It shows a listed file or shot, takes in completed opens and reopens
files after disk changes or a change of options. It calls `survey` to load survey files,
read positions, check records and restore a join when a replacement has the same trace count.
It handles correlation requests (`setCorrelate`, `stopCorrelate`) and results
(`takeCorrelate`, `notePicks`, `discardHold`). When an open ends, `endOpening` can close
a derived view whose original failed to reopen (`closeDerivedOf`). Once a job releases
a file, `showHeldBack` restores the panels waiting for it.
The flow reads and applies the leap-second table (`reloadLeaps`, `adoptLeap`), queues
time reads (`queueLeapReads`), records each result (`takeLeap`) and resumes paused
panels when the job ends (`finishLeap`, `resumeLeapReaders`).
It lists files in the file list (`startListing`: a pending drop check is cancelled, the folder's
watch stops until the scan, which runs as a job, is done).
`core/state` imports it as `flowFiles` and passes on `MaxNotices`, `openChoiceOf`,
`partnerOf`, `surveyInEffect`, `indexCache`, `adoptDerived` and `watchRecording`.

`core/flows/references.nim` coordinates storing, generating, selecting, deleting and renaming
archive entries, the preview of the record on show and the reference windows. A View opened
from a record tracks reversal and time shift edits to its original trace. It takes the next
record shown after its source file closes. A read reply is applied only to the View that
requested it, using the job ID. The flow updates the archive and clears a selection when
its entry is deleted. It uses `base` to apply selection and command rules, `survey` to mark
the project document changed, `files` to restart correlation and
`plots` to show when a deleted reference is no longer available. `core/state` dispatches
the commands and job replies.

`core/flows/transfer.nim` starts slices of recordings by shot log (`cutGatherCmd`),
exports the shot table's source points as SPS (`exportShotSpsCmd`), and queues records
database transfers (`importDatabase`, `backupDatabase`). It records slice and SPS
job outcomes (`finishCut`, `finishSps`). `core/state` supplies the slice check
(`cutProblem`) and applies the import result (`finishDbImport`).

`core/flows/shotlog.nim` follows the trace under the pointer, the selected signature or the
selected file to a shot-table row. It advances the table's sort and maps selected rows to
survey points and to traces of the file shown. It uses `base` to show a record and pin a trace
map's job inputs, `files` to replace the shown file and `project` to stop an obsolete trace
map. It also takes back what the shot log's jobs return: a read import (kept in the shot table
or, with no open database, for this run only, with the column map the project remembers), an
import's merge, and the shot table's own reads and edits, whose new view follow, the map and the
chosen rows adopt; it holds the calls source of a write until its job is back and asks the
template totals after a merge. It uses `records` to pin what a job was given and `survey` to
hold the calls' source, mark the project document changed and restore the layer's scale and
visibility (the layer itself is added by the shot flow). It also applies the shot log's
commands: import (with its map review and answer), clear, grid layout, a cell edit with its undo
and redo, and the answer to an import's question. `core/state` passes on `followAnswer`,
`shotSortStep`, the shot log's three sentences, `ShotEditNeedsTable` and the shot table's edit,
undo and redo, and routes selection, trace map, the shot log's commands and shot job completion
to the flow.

`core/flows/mapqc.nim` coordinates the first-break picks used by the plot overlay, the
record's noise check and the map filters. It starts and cancels pick jobs, takes their
results, and keeps track of the results and guides each panel uses. It calls `panelviews` to
refresh and resample panels that scale traces around the expected first break.
It also combines the record and survey reads for `templateView` and `filterHits`.
It handles commands to store the vibrator QC profile and weights and to set or clear
project QC limits. The profile and weights can also be held for the session.
The flow uses `base` for refusals and `survey` to mark the project document changed.
It runs the map's record checks using units from `geometry`, holds the survey inputs
until the worker returns, and handles geometry replies separately from pick results.
The position check has one source, the Recorded layer of an open file, and decodes no header.
`positionSourceOf` names it with a `case` over what the session was made as
(`session.openKind`), without an `else`: a file on disk has its own layer; a correlated view
and a correlated copy have their raw file's, and are judged as that file (its keys, join,
stations and unit) while it is open with as many traces; a gather held in memory, whose
headers hold the positions in force, and a signature file have none. The job reads the layer
in place, held by `holdRef` until it ends, names the raw file in its `reads` beside the copy,
and waits while a job is making the layer. Where there is no layer (none for this kind, the
raw file closed, the layer's job cancelled or failed) the check is given why
(`GeometryAsk.positionWhy`, the words of `noLayerWords`) and says it in the filter, the
summary and the Headers window's column.
It plans the map's spreads and reads the folder's shots too, and `followMapWork` runs the
follow-ups in order: spreads, shots, record checks, first breaks, break filters, units.
It ends the map's jobs (record checks, the folder's shots and the planned spreads: `endMapWork`).
`core/state` passes on `TemplateView`, `templateView` and `filterHits`.

`core/app/stationsuggest` owns receiver-position suggestions and their input keys per
shown panel. `followSuggestion` takes the shown first breaks, gather-order positions
and stored pick marks, the station moves in effect and the project and offset units.
Call it after any of those inputs changes, with updated mark and move revisions; it
compares the positions themselves, so coordinates that refresh later ask again.
It queues a background fit on a snapshot and returns the result slot to pin with
`holdRef`. Pass job ends to `finishSuggestion` while the slot is pinned. The current
job alone can publish a result. Read it with `suggestion` and clear the panel's entry
with `clearSuggestion` when the panel closes or stops showing first breaks.

The worker uses first breaks from the position in force, excluding unconfident picks,
replaced times and traces marked bad or cannot judge. It adapts projected coordinates
to metres for processSEG's `fitStation` and selects offsets greater than the shown
model's crossover plus a 50 m margin. A move larger than the margin triggers a fit
with the offsets measured again from the first suggestion. `suggestWords` gives the
evidence, including the picks' scatter and the estimated shot-delay slope, with its
bearing, that would explain the lean. `suggestedPosition` supplies the proposed
coordinates in the project's unit for a separate station-move decision.

When a move is in force its coordinates are the starting point. Traces still carrying
the previous position are excluded until the gather's coordinates refresh.

`core/flows/records.nim` holds the project's two lists, the station moves and the trace rules:
what follows a change of either: a station edit (`followMoves`, with `docChanged`) queues the
moves of the open files and, for a stored change, marks the project changed and writes the lists
to the records database (`writeLists`); a rule edit (`followRules`) reads the panels that show
traces again and, for a stored change, marks the project changed and writes the lists. It holds
the edit that changes the moves (`applyMoveEdit`) or the rules (`rememberRuleEdit`) and keeps it
in the history, what refuses an edit while the lists are opening or the database is being
imported (`listsEditProblem`), the two calls that replace a list (`setStationMoves`,
`setTraceRules`) and the commands that edit one (`stationMove`, `traceRuleCommand`,
`keptListCommand`, `traceRulesAction`). It uses `base` for the overlay edit and the
history, `geometry` to queue the open files' moves, `panelviews` to resample and `survey` to
mark the project changed. `core/state` imports it as `flowRecords`, dispatches the list
commands and the treat-as command to it, and passes on `setStationMoves`, `setTraceRules`,
`traceRuleWords`, `keysHeld`, `undoKeptEdit`, `redoKeptEdit`, `undoTraceRules` and
`redoTraceRules`. `utcWords` (a time in words) is in `reads/helpers`.
The records flow applies remembered Treat as choices to file entries and queues writes for
the parts changed by a kept choice. A treat-as command (`treatAs`) forces the kind and the
order, and when the choice is kept it is stored with the file's content, found by a
look-up (`takeTreated`) when not yet known. It queues changed kept trace edits, creating
content with its first edits when needed, and links open paths that share content so they
share their edits. It uses the files flow to queue hashes for possible matches and refresh
changed edits.
The state module calls the records flow to report edits whose writes could not be confirmed.
The same flow holds the identity of each open file: the stamp and what the records database
holds of it (`takeIdentified`, `takeLookup`), the content it is confirmed to be (`confirm`)
or the new one it becomes (`becomeNew`), the hash of every byte that decides between
candidates (`takeHashed`, `reidentify`) and the contents the user asks to forget
(`forgetFiles`). The message and command handlers in `core/state` call the records flow for
these operations. It also retries unanswered lookups (`followLookups`), refuses edits while
a file is being checked (`refusesEdits`), and handles completion of file-memory, edit-import
and edit-export jobs (`endMemoryWork`). It lists remembered files on a job (`listMemory`,
`takeMemoryList`) and checks their locations by folder (`takeLooked`, `followMemoryLook`).
The records flow handles edits to the traces shown in a panel (`editTraces`). For a
receiver or CMP gather, it applies edits to the source files and queues kept edits together
(`editGather`). During each inbox drain, it checks for changes to source edits and
refreshes open gathers (`followGatherSources`).
The records flow exports kept edits to a file (`exportEdits`, `takeEditsList`) and applies
imported lists or earlier offers to the open file in one undo step (`importEdits`,
`takeImported`).
The flow matches store replies to requests in `takeRecords` and sends write results to
`takeWriteAnswer`.
The write handlers update the kept edits' revision and merge
base (`takeEditsWritten`), merge edits written by another instance (`takeTheirs`), bind
files to newly made or remade content (`takeMade`), join duplicate contents and take the
joined edits (`joinInto`, `takeJoinedEdits`), and distribute gather write results to the
open files (`takeGatherWritten`). They report write failures through `sayWriteFailed`.
On a database switch or quit, `handOverRecords` queues pending edits and processes store
replies through `takeRecords`. Retries share one deadline. Other messages wait in
`heldMail` for the next inbox drain. A project switch allows two seconds (`HandOverWait`).
`forgetFileMemory` reports unconfirmed edits before clearing local edits and bindings.
`adoptRecords` drops the shot table view and rebinds open files to the new store.
An import can force a reopen without handing edits over again. If the close finishes late,
`reopenIfImportClosed` checks the store, project folder and import hold before reopening.
The flow adopts the trace rules after a store reply or import (`adoptRuleBaseline`).
`core/state` passes in `dropOldJoins` for an empty survey reply because clearing joins can
reopen files. Of the hand-over routines and constants, it re-exports only `HandOverWait`.
`core/flows/geometry.nim` holds the station moves of the open files: every open file and
gather takes the moves (`queueOpenMoves`, `followMoves`), the exclusive job that applies them
with its result and end (`takeMoves`, `finishMoves`), the readers of the panels that show the
file paused for it and resumed, and the read of a trace's own header position
(`askOwnPosition`). A raw file and the correlated views of it made on demand have the same
keys, which take a move once and give it back once: the first open file with them
(`keyHolder` in `core/reads/survey`: the raw file, or a view whose raw file was closed) has the
job, and what the move replaced is remembered for it. That job, and a join's, has the paths of
all of them to itself (`keyPaths`), so no reader of a view reads keys while they are written. A
view whose making ends while such a job waits or runs is made again after it (`takeCorrelate`). It uses `base` for the move queue and the held bases, and `survey` to read
a file's positions again. The change of the project's document (`followMoves` with
`docChanged`) is in `core/flows/records.nim`. The same module holds the underlays of the map: the list
changed by a command (`underlayCommand`), each picture opened on a job (`startUnderlay`,
`takeUnderlay`), the open project's list loaded and dropped (`loadProjectUnderlays`,
`dropUnderlays`), the pictures placed again when the map's system changes (`reopenUnderlays`),
the stall notes and the end of a job without an answer (`noteUnderlayStalls`,
`underlayJobEnded`). It also holds the units and coordinate systems of the survey: the
project's system set or taken away (`projectCrs`), a survey file's system chosen (`chooseCrs`)
and a looked-up system taken in (`takeCrs`), the files waiting for a system and the one choice
for all of them (`waitingForCrs`, `chooseWaitingCrs`), the system list asked for
(`needCrsCatalog`), and the units the data name, their order, and the log line when they
disagree (`unitSources`, `unitsDisagree`, `followUnits`). It uses `base` for refusals, the
map's follow-up and releasing, showing and watching sessions, `files` to refuse survey work, and `survey` to mark the project document
changed and to load or keep a file's system. The flow also refreshes plot and map selection
links (`relink`), shows the shot record for a map point (`showPoints`), and collects and shows
receiver gathers (`startReceiverGather`, `takeGathered`) and CMP gathers (`startCmpGather`,
`takeCmpMail`). It uses `files` to show records,
replace the main panel's file, word the gather, mirror its edits, note its source files and
keep the index cache. `core/state` passes on the unit and CRS names and the
receiver-gather refusal messages that name no survey state.
The `core/noisearea.nim` module maps the noisy-trace test settings and findings from
processSEG's exclusion rules into the viewer's words.

`tests/tstateowners.nim` holds the state of `core` to its boundary, from the source text. Every
field of `AppState` whose type is not a `core/app` module's own is listed with the group it
belongs to, and a new field has such a type. The exported fields of the object types in
`core/app` and in `core/appstate.nim` are listed. Both lists only shrink. No file under
`ui/`, `remote/` or `view/` imports `core/appstate` or a module of `core/reads/` or
`core/flows/`, and `core/state` exports none of them by name, path or alias.
A routine of `core/reads/` changes nothing that outlives the call: no call of a known writer (a
hold, a kept join, a send, a post, a job, a sort step), no assignment to the state, no changing
call on it (`add`, `incl`, `del`, `inc` and the like). A per-thread diagnostic counter that only
tests read is not state a read must leave alone. A tripwire beside reading each body, not a
proof. It cannot see a write made by a callee, an alias, a state parameter under another name, a
one-line proc, or a writer called without parentheses.
`privateAccess` appears only in
`core/state.nim`, `core/reads/` and `core/flows/`, nothing under `src/` imports `core/state`
or `core/appstate` with `{.all.}`, and `core` has no `include`. Imports
point down inside `core` too: a `core/app` module, `core/appstate.nim`, a read and a flow do
not import `core/state`, `ui` or `remote`; a `core/app` module imports no read, flow,
`core/appstate.nim` or other `core/app` module, `core/appstate.nim` no read or flow, a read
no other read and no flow, and a flow no other flow, except for the pairs the test lists.
No file in
`core/reads/` or `core/flows/` is over 3,000 lines. Each routine of `core/state.nim`, of
a file it includes, and of a module of `core/flows/`, of 60 lines or more is listed with its
length, so a change of length shows in the diff.

Vibrator analysis lives in these modules.

| Vibrator analysis module | Responsibility |
|---|---|
| `core/vibanalysis.nim` | Public import path and vibrator signature analysis. |
| `core/vibanalysis/sweepfacts.nim` | Wording of measured sweep shapes and their difference (`sweepDifference`); the measurement and tolerances are processSEG's. |
| `core/vibanalysis/planmatch.nim` | Plan comparison by sample count, rate, alignment and signal difference. |

## The SPS preview

`core/app/surveydoor.nim` holds canonical survey paths from window requests. For a
single-file show the file list can identify the kind immediately, or the open job
can report it through `mkOpenSurvey`. A browse offers its named survey files together
through `mkNamedSurvey` independently of the Files listing. The UI drains the holder
each frame and offers the paths to Import survey.
The window's Import action applies the survey admission checks.

`core/app/surveypreview.nim` submits a cancellable job on the peeks lane. The job reads
up to 256 KiB and previews the first 200 lines by default, then posts a preview or a
column problem using the kind supplied by the file row. The selected row keeps its
lines. Other ticked rows use the same job and keep only summaries keyed by job ID.
`view/surveyrows.nim` formats the file details and any filename disagreement. A SEG P1's
lines are posted as they are; any other file's are the SPS reader's, each with its
verdict, which `ui/imgui/surveypreviewdraw.nim` draws as returned. An edit submits the preview job again: choosing a file row, changing
the columns, or changing Read as reads the head again. Invalid columns are that
preview's problem, not a failed job. A preview cut short by either limit reports that
more remains, so the caller can request a longer preview. The request uses explicit
SPS choices when supplied, then the path's edit in `core/app/surveydraft`, the
project's kept choices or the specification. The window sends a whole reading with
`ckSurveyDraft` and attaches each edited row's choices to Import. During a reread
after an edit the previous lines and row summary stay visible.
`view/columnbands.nim` turns the preview's columns into fixed-width
ruler marks and field bands.

## Checking code moves

Run `nim r tools/movecheck.nim check --base:REV moves.txt` from the repository root.
Give each source and destination its own line, such as `file old.nim -> new.nim`.
Paths are relative to the repository root. The checker normalises them before grouping
moves, so `new.nim` and `./new.nim` refer to the same file.

Repeat a source to split it across files, or a destination to combine sources.
The checker assigns exact matches after applying the map's `sub` rules, then uses
same-name matches to show what changed. A changed overload cannot claim an unchanged
overload's place. The checker compares keywords once per matched pair. Moving
a declaration between `const`, `let` and `var`, or changing `proc` to `func` or vice
versa, fails the check.

Every item removed from a source has one unchanged arrival among that source's
destinations, or is named. For an item without a name, `removed` shows its first
code line, source file and line number.

The checker reports drift when a destination mentions a type and cannot reach a module
that defines its `==`, `<`, `<=`, `$`, `cmp` or `hash`. An operator can be declared directly
at module level or inside any branch of a module-level `when`. It counts for every named
type in its parameter list, such as `ref Unit` or a type used in the second parameter.
The checker skips the operands of `typeof(...)` and `type(...)` in that list.

A file reaches a module through top-level `import` or `export` statements, including comma lists,
`lib/[a, b]` groups and re-exports. An `import` inside a `when` reaches only the operators under
that same `when` condition, and the checker ignores exports inside `when` blocks, strings and
comments. `from m import x` does not reach the module,
and `import m except ==` leaves out the named operator. A split is checked the same way: a
destination that mentions a type must reach the module that defines its operator, even
when that module is another destination.

- The move comparison looks for arrivals among additions to a destination.
  The checker also reports a change to an existing destination entry's
  governing section keyword when the entry's text is identical.
  `git diff --numstat BASE -- <destination>` covers that file: a deletion count
  above 0 means its own lines changed.
- A pair whose keyword and body both changed shows the keyword only.
- An identical pair with a changed keyword is counted under moved.
- A surplus copy is printed only, under `surplus copy of` followed by the item
  name, file and line. Other unmatched additions are printed under `new`.

## Rules that keep the toolkit replaceable

1. **No toolkit types outside `ui/`.** `core` and `view` use their own `Vec2`, `Rect`, `Rgba`
   and `Key`, never `ImVec2`, `SDL_Window` or `ImPlotPoint`. `platform` takes native handles
   (`HWND`, X11 `Window`) as pointers.
2. **The UI never mutates state.** It reads view models and issues `Command`s. An
   immediate-mode frontend reads everything each frame. A retained-mode frontend (Qt,
   GTK, Merenda) instead compares `revision` counters and updates only the widgets whose
   models changed. That is why the counters exist even though ImGui does not need them.
3. **Heavy work never runs on the UI thread.** `core` jobs run on workers and post results.
   The frontend drains the inbox once per frame (or per event-loop turn).
4. **Pixels are computed in `core`/`gpu`, not in widgets.** The sample-to-colour mapping,
   decimation, wiggle geometry and the cursor readout (screen point → trace, sample, value,
   header) are plain procs with tests. The widget only places the result.
5. **Platform features go through `platform`**, given a native window handle. The
   frontend passes `SDL_PROP_WINDOW_WIN32_HWND_POINTER` and similar. A different toolkit
   passes its own handle and gets the same Mica, dark title bar and tray.

6. **`parseSSDAT` and `parseSSVIB` are libraries of their own.** They decode a vibrator
   controller's `.dat` and `.vib` signature files and write them through parseSEG, each in
   a repository of its own (`deps/parseSSDAT`, `deps/parseSSVIB`). Nothing in them
   imports viewSEG, and under `src/viewSEG/` only `core/sigdat.nim` imports parseSSDAT and
   only `core/sigvib.nim` imports parseSSVIB (`tests/tlayers.nim`).

7. **Only `core/tiffpixels.nim` imports nimJPEGio.** It supplies the JPEG decoder with
   the TIFF tile or strip, any shared tables and the block size limits. The TIFF reader
   checks the dimensions and colour model and requests RGBA8 pixels for the underlay.

8. **Under `src/viewSEG/`, only `core/tiffpixels.nim` imports nimDeflate.** It decodes Deflate
   strips and tiles into a buffer sized for the uncompressed TIFF block.

9. **Under `src/viewSEG/`, only `core/missingpdf.nim` imports nimPDFio.** It formats the Missing
   traces report and sends its bytes to a caller-supplied sink.

Swapping toolkits means writing `ui/<toolkit>/` (widgets bound to the same view models and
commands), plus `gpu/` if the new toolkit is not OpenGL. `core`, `view`, `platform` and all
tests stay as they are.

## Missing traces PDF

`core/missingpdf.writeMissingPdf` takes the rows in their display order, the figures for
the whole result, whether the report is the Folder tab, the title, project and creation time.
The caller supplies the filter text when it narrowed the rows. Figure lines are `countsLine`
and `statisticLines` for that tab, the same words the Missing traces window shows. No row and
no filter says that every station the template calls for is in the data. A filter that left
no row says there is nothing to show. The report uses portrait Letter by default and also
supports A4. The table reads down each column group, then across the page. Each group repeats
the column headings, and each page has a numbered footer. The title and column headings
use Courier-Bold. Other text is Courier. The first page reports any characters replaced
by question marks.

The writer passes one page at a time to a callback, followed by the cross-reference table
and trailer. nimPDFio retains object offsets until that final chunk. The caller owns the
destination and discards partial output after cancellation or a write failure. The writer
checks cancellation before each page.

The File and Folder tabs share their CSV export workflow with PDF. The window captures
the rows, filter, figures and paper when the save dialog opens. The background job
checks the protected paths, applies the filter, and streams through
`core/app/missingpdfexport` to an exclusive sibling part file, named
`<destination>.<process id>.tmp`. A failed write, flush or close says "cannot write" with the
destination's name. It checks the flush and close before committing the job and renaming that file.

## Job row reduction

`core/records/jobcountrows` reduces an open recording's observations on a worker. Shot
gathers use the selected X record. Sliced receiver gathers use every O range at the
receiver's line and point, including ranges at different indices. A shot's key is its
time (UTC microseconds), never a log index or a row number, so reshoots contribute
separately. When log rows share a time the first is the shot: a later row is called for
nothing, and a gather or trace matched to it is counted as "shot time is repeated in the
log". A sliced trace must name the matched shot's source station inside the receiver's O
calls. A called
shot/receiver pair establishes presence once even when a trace is killed or its
samples fail to decode.

Quality counts one observation per pair and physical component. It prefers usable
copies with finite RMS and breaks ties in recording order. SEG-D group indices
remain distinct within the same reporting family. Equivalent SEG-Y axis codes share
a key. A component is expected if it occurs at two or more stations and at least
half the seen stations. Source component coverage uses distinct line and point
pairs. Each timed shot is judged against that shared plan. Unclassified codes
contribute to aggregate totals.

Each row also sums the signal-to-noise ratio (dB) of its measured units and counts them.
The records database keeps the signed sum, count, both errors and the sum of absolute
dB per shot and receiver and in their component rows. Untouched values are NULL. A
counted row without a measurement stores zero for both sums and the count. The record's
first-break judgement on the scan's thread measures the ratio (`core/snrwindows`) and tags which trace
carries each unit's value (`SnrCarry`), so a unit counts once: a node of named axes by its
vertical, in All alone; a node of three unnamed components by the one copy of their shared
physical component the reducer keeps, in All alone; a hydrophone or a rotated axis in All
and its own group. The value rides on the winning copy like its RMS. An unmeasured unit,
a killed, dead or undecoded copy and a non-finite value add nothing.

The non-killed count includes each key with any non-killed copy. Receiver rows apply
log validity. Source rows keep measurements for all timed shots. The reducer keeps
calls, unlisted pairs and observations in a private scratch SQLite database with a
2 MiB page-cache target, in a file of the folder the caller names (the program's index
cache folder, else the temp folder; never a data folder, and never one SQLite picks from
`TMPDIR`). Finishing or discarding the build releases the workspace and removes the
file. The result holds row totals,
measured opportunities and diagnostic counts for the file.

`finishJobFileRows` splits one file's build by owner for a commit: each shot (or sliced
receiver) the file owns, each of its called pairs as a destination row naming that owner,
and the fold of its placed traces per bin; an invalid shot's calls keep no counts and no
bin. `core/app/jobcountplan` turns a counted file into the store's `JobFileCommit`: every
owner names all the files of the add that hold it. `core/app/jobcountadd` counts each
selected file once, keeps its kind, content and owner keys, and parks its commit rows in a
scratch database (`core/app/jobcountpark`, in the program's index cache folder, else
the temp folder) until every file is counted and the kinds agree; then it asks the store file by
file from the parked rows, so an add holds one file's rows at a time and reads no file twice.
## Job count errors

`core/records/jobcounterrors` holds the arithmetic for the error kept beside each stored job
figure, in that figure's units. A field with C occurrences in E opportunities is charged
k × C/E for k changed ones, or k itself when E is zero. A shot-status change moves a count
only where the totals determine it, and only while it carries no error. A relation change
moves no value, only errors. An RMS sum and its weight move together or not at all.
`jobcountstatus` uses it for a receiver's loaded count. Job rows and their component
parts store the signed SNR sum, measured-unit count and sum of absolute dB. The
Database tab, its CSV and the agent's job-count page read those totals; the mean
is the summed dB over the summed count, and a shot summary counts valid shots only. The
absolute sum supplies the exposure for SNR sum errors, so +10 dB and −10 dB still
contribute 20 dB of exposure when their attribution is uncertain. A status change
or file debit that would make the absolute sum negative stores zero and adds the
deficit to the signed sum's error, separately for the row and each component.

## Job counts on a shot-status change

`core/records/jobcountstatus` moves the stored counts when a shot's status changes. The
receiver rows and the fold count valid shots only, so a measured shot (its S row has a
counted expectation) that an import's merge or a status edit (and its undo or redo) turns
void, or that a merge removes, comes off them, and one turned valid goes back on, in the
same transaction as the shot-table write (`mergeShotLog`, `editShotCell`). Which
receivers a shot calls, and their bins on the job's grid, are found on the write's worker
(`callsFor`: the union of the X records at the shot's station for a shot-gather job, the
receivers whose O records call that station for a receiver-gather job). The worker
(`core/app/shotcalls`) reads the job's stored grid and places each call with the survey
join a job-count Add places its traces with (`core/joinedsurvey`: the survey files'
stations and X records, copied on the UI thread once for each survey and read in place by
every job; the write holds its `ref` until its job ends), by the shot's stored line, point
and index and the receiver's line and point (`callsWithFold`). It has no position step of
its own and reads nothing else of the survey, so a survey file that comes or goes while it
runs changes nothing, and an import, a status edit, and its undo and redo move the fold in
the bins the add counted it in (a reshoot listed under another index in its own). The store
names
the measured shots a write moves; a write sent without their calls writes nothing and
answers `needCalls`, and the worker asks again with them (at most `CallRounds` times).
The shot's own totals make a move exact (present at every call or at none; a whole
template supplied moves its traces, components and fold exactly; a figure it did not have
moves nothing). A one-call shot moves its signed SNR sum, measured-unit count and
sum of absolute dB with its RMS figures. Each component's part row moves by the same
rule (a row left all zeros is not stored). For ambiguous moves each receiver's absolute dB sum supplies
its SNR exposure per opportunity. The receivers carry the estimate in their errors,
and a partial shot's plan moves in its bins with the unknown share in each bin's
signed balance, which the inverse change takes back. A bin never goes below zero: one that
holds less than a void takes stays at zero and its balance keeps the deficit, which a
restore onto a bin at zero leaves off, so it gives back what the void took. A bin's row is
found by the grid's first inline and crossline numbers, as the add writes it. The S rows
keep their figures: the
summaries filter on the current validity. Clear shot log drops every shot's credit
(`dropShotCredit`): the receivers' counts become unmeasured, the fold bins go, and the
files a row lists go with them. Clear shot log shares the job-count clear's reset of
the receiver figures and ownership, including the mixed append mark and revisions.
Clear shot log keeps the receiver plans.
Each move advances the count revision.

## Job counts on a relation change

`core/records/jobcountrelation` charges an accepted relation change to the stored counts'
errors only (D438), in the survey fill's transaction (`replaceSurvey`, before the new plan
totals are written). The fill's worker (`jobsurvey.relationChangeOf`) compares the survey
last filled this session (`surveycount`, forgotten when Database > Import replaces the
database) with the new one: a side's identity is a hash of
its relation records' content, and each station's loss is the old calls the new records no
longer make. The store remembers every identity it accepted (`meta`, `relations-x:` and
`relations-o:`) and charges a side only when its identity is new, a side was held before,
and it is the side the project counts by; without the old plans every counted row is charged
for its stored plan total. A call lost or gained, when the fill has the stored grid and
the preplot positions, charges that bin's `error_fold` and leaves its fold; the map tooltip
reads that error. Each changed R or S row's absolute dB sum supplies its SNR exposure
for calls lost. A station that only gained a call is not charged on its R or S row. Each
charge advances the count revision.

## Job count switches

`core/records/jobcountswitches` says what one file does to the stored rows and gives the
changes as signed values. A shot gather owns its source row, a sliced receiver gather its
receiver row, and the rows on the other side that the file calls are its destinations. Each
side has an append or overwrite switch.

`decide` is asked per owner row with two sets of confirmed content ids: every file the row
was counted from and every file the add holds for that owner. The answer does not depend on
the order of the files, nor on whether the stored set is read before the add or between two
of its files.

- Append on the owner's side: a stored file is skipped and any other is added to the row.
- Overwrite, a receiver: the files of the add sum up and the row ends as that sum. The same
  set is skipped. A set grown by new files adds only those, with no debit. An add that lacks
  a file the row holds, one part of the stored set alone included, replaces: its first file
  sets the row, the old share comes off once and the rest are added.
- Overwrite, a shot: a shot gather overwrites its shot. Only the one file the row was counted
  from is skipped. A later file of the same shot in one add replaces the earlier one, whose
  share comes off the rows and bins that add wrote.

Bytes already counted are read again only when the other side is overwritten, to repair it.
Such an overwrite resets a row at its first reach in a selection and leaves rows it never
reaches. Every file carries the whole plan of its owner as `expected`, so the called pairs
are counted once per owner: a file added to a row that already holds one adds what it saw
and not the called pairs again, on the owner and on the rows it calls. A receiver with ten
called shots, four in one file and six in another, expects ten, and each of those shots
expects it once.

A void shot's file can update its own row and file links. It leaves receiver rows and
fold unchanged on both the first add and a replacement. Even under Overwrite, its calls
do not mark a receiver as reached. If the shot was counted before it was voided, the
status change already removed one expected shot per call and one loaded shot per call
where the shot was known to be present. With multiple calls, traces, RMS, faults and
component parts that cannot be split exactly stay on the receivers. Each receiver
carries its estimated share in the corresponding error (D323).
For other replacements the old file's share comes off the appended rows and fold
bins in full, not clamped to what a row holds: exactly where the totals determine it,
otherwise as whole units spread over the calls it is given, so those calls add back to the
owner, with the rate added to the errors. Each owner's share is its own row's, spread over
the calls that owner makes, so a file of several shots takes each shot's share off the
receivers that shot calls. The bins lose it under either switch: an overwrite of the other
side resets its rows, never the bins. A call with no bin is counted as not binned, not
dropped. A row keeps a signed estimated balance; a shot-status change moves a bin's balance
(`jobcountstatus`).

One file is committed in one transaction: the links from each owner row to that file, the
rows on the other side, each field error, the keys reached in the selection (kept only while
it runs: dropped when it ends or another starts), the fold bins and the count revision. Each
row on the other side and each bin names the owner whose call it is, and follows that
owner's decision: an owner that skips the file (bytes it already holds) credits nothing
there, so a two-shot file whose one shot is already in adds only the other. A file of the
other gather kind than the project counts, or read against another revision of the shot
table, is refused. The same step sent again writes nothing. A selection that stopped
continues at the next file not yet committed.

Removing a file group debits only owners that file is attributed to, and only their calls
and bins: a shot another file replaced since lost this file's share then. One part of a
split receiver comes off without the called pairs another part still holds: the receiver
and each shot it calls keep their `expected`, and lose only what that part saw; the last
part takes the called pairs with it. A moved copy is the same content. Changed bytes, and a
file that could not be read, are not debited. Where a later reset or a mixed append means
the old share cannot be taken back exactly, the amount is charged as error instead of
subtracted. A remove that debits moves the count revision. Deleting a shot or receiver row
(the shot table cleared, a survey replaced) deletes the file links it held.

## Trace panels and their roles

`AppState.panels` is a list of trace panels (`core/panels`); the Seismic window is panel 1
(`MainPanel`). A panel has a **role** (`PanelRole`): `prSeismic` is the whole plot, `prAux` is
the Aux window, a second panel of the same reader, layout and drawing path
(`ui/imgui/tracepanel`) whose layer 0 has a trace filter fixed to auxiliary-only and whose
source follows the Seismic window's (`followAux`, after every command and inbox drain). What
a role has is data, not code in the window: `capsOf(role)` is a small capability record (a
record stepper, the display modes, the gain types, the first-break overlay, the filters, the
sort, the Seismic / Aux toggles, the gear's tabs and sections, the groups of the right-click
menu). `view/strip` and the toolkit layer draw what it says; the state refuses the commands
a role does not take (`AuxRefused`) and cleans a display to what the role can show
(`forAux`). The Aux window's own display and header are `Settings.aux`, apart from the
plot's defaults. The panel starts no record-level job: first breaks follow a panel only when
its overlay is on, the record's check and the template's follow the record the selection
names, and the panel never moves that; closed, its layer is empty and its reader reads
nothing. The window is `awAux` in `ui/imgui/windows` (closed at start, docked below the
Seismic window the first time it is opened); `ckAuxWindow` carries its open state to the
core, so that agent control can open it.

The window's modules share `ui/imgui/paneloutput`, below all of them: what the window asks
its caller for (`PanelOutput`), the change of view its controls ask the plot for (`ViewAsk`),
the control tooltips and the hint for an auxiliary-only file with no marked traces (`auxHint`).
The strip controls and their popovers are in `ui/imgui/tracestrip`. `TraceStripUi` keeps the
scale and gain inputs, sort and Go to record popovers, and layout in private fields between
frames. `tracepanel` passes the current viewport to the controls and receives their commands
and view requests.

The References window's commands, the shared name buffer and the tooltip live in
`ui/imgui/refoutput`. Store as reference (`StoreDialog`, `openStore`, `drawStore`) lives in
`ui/imgui/refstore`. The archive list (`ArchiveUi`, `drawArchive`) lives in `ui/imgui/refarchive`.
The Generate dialog (`GenerateUi`, `openGenerate`, `drawGenerate`, `generateExplain`) lives in
`ui/imgui/refgenerate`. `ui/imgui/references` keeps the window, holds `ArchiveUi` and `GenerateUi`
as private fields, and re-exports the names the rest of the window already used.

The trace menu, the menus on an edit mark and on the display header, the edit keys, and
the popovers and dialogs they open (a trace's own filter, its time shift, Store as reference, the
auxiliary marks, the station move) are `ui/imgui/tracemenus`, with a state of its own
(`TraceMenusUi`, private fields): `tracepanel` snapshots a menu with `openOn` or `openMarkMenu` and
draws all of them with `drawPopups`. The gear popover (its Look, Traces and Scales tabs, and the
display header's fields, which the header's menu draws too) is `ui/imgui/plotgear`, with a
state of its own (`PlotGearUi`); `tracestrip` opens and places it.

The analysis windows (New plot) are `ui/imgui/plotwindows`. What one asks its caller for
(`PlotWindowsOutput`), a window's mark, and the number boxes, limit
boxes and popover placement the windows share, live in `ui/imgui/plotoutput`. Freeze's
label and tip live in `core/spectrumdocs`, Reset's in `core/optiondocs`; the Envelope and
Correlation tables, and the plot windows' Reset and Freeze rows made from those words,
live in `core/plotdocs`. `plotwindows`
re-exports `PlotWindowsOutput` and `markName`. A vibrator window's roles
table, settings wheel and the findings those hold live in `ui/imgui/vibsettings`
(`VibSettingsUi`, private fields). `plotwindows` holds that state as one field and does
not re-export it.

## Signature files

A vibrator controller's `.dat` and `.vib` signature files open like any file (File > Open, the
Files list, a drop, the command line, a recent file) and are told by their content, after every
SEG kind (`core/filekinds`: `fkDat`, `fkVib`), never by their extension. Both go through one seam:

- `core/sigtypes` holds the plain values the rest of viewSEG may use (`SignatureFacts`,
  `SweepInfo`, `ControllerQc`, the choice); no library type crosses the two readers.
- `core/sigjudge` is what the Vibrator window adds for a signature file, pure: the ground
  force's polarity against the reference (reported, never changed), the controller's QC beside
  viewSEG's, and a `.vib` header's weights per vibrator across a folder.
- `core/sigdat` (the only module that imports parseSSDAT) and `core/sigvib` (the only one that
  imports parseSSVIB) are pure: bytes in, SEG-Y or SEG-D bytes out. They make no file system
  call (the libraries' path procs are never called: `tests/tlayers.nim` greps for them).
  The SEG-D bytes use the same write options as the in-memory image.
- `core/signatures` reads the file's bytes through `fs` (at most 64 MiB), calls the reader,
  opens the SEG-Y Rev 2.1 it wrote into memory with parseSEG's `openSeismicBytes`, and posts the
  session. **No file is written** on open: no index cache, no temporary file. `Session.path` is the
  signature file's own; `Session.signature` holds the facts; the parseSEG file is `inMemory`.
  `openSignature` is that path as a session. A batch write uses it for a signature file that
  is not already open, writes the in-memory session, and drops it. A file that cannot be
  decoded is a failed row and does not stop the rest. Writing that open file as SEG-D, with
  no option that changes samples or which traces are written, reads the file again through
  `fs` and writes the library's SEG-D bytes. Positions a survey join filled into the keys
  are not in those bytes, and the result says so. Any such option keeps the keys writer,
  and the result says the file's own header block is not carried.
- A `.dat` is four traces (reference 21, reaction-mass force 18, baseplate force 19, the
  controller's ground force 20, the sum of the two); a `.vib` is 13 in the order
  `voForces` writes (the same four roles of set B first, then set A's 258, 257 and 267, then
  the hydraulics, drive and per-cycle values). A baseplate or reaction-mass weight that is
  non-finite, not above 0, or above 1,000,000 lb opens without those two computed ground-force
  traces (`groundForce` empty); the open's message says which weight is unavailable. All are
  auxiliary to viewSEG (`auxLike`); the
  trace names come from the layout (`Session.traceNames`, shown by the readout and the display
  header); samples are raw counts exactly as recorded. A signature file adds nothing to the
  map, has no shots and no cache.
- The Vibrator window takes its roles from the codes and applies no typed mass. In an
  eleven-trace `.vib`, each set has a reference and two accelerations. For both the window
  and folder QC, `applyFileScale` puts the reason ground force is missing in
  `SignatureAsk.forceProblem`. `vibratorOf` returns that problem before reading any role,
  leaving the plots and QC rows empty. In a project, `openPlot` takes the window's traces
  from the QC profile's accelerometer set for every `.vib` opened without settings given,
  whether or not its ground force was computed.
- **A folder of sweeps.** The scan and the watch read each signature file's header through `fs`
  (`core/sweepinfo`: a `.dat`'s first two blocks and its last, a `.vib`'s 47 bytes) into
  `FileEntry.sweep`; no sample is decoded. `view/filetable` has the sweep columns (`sweepCell`)
  and the Trigger sort (`sweepKey`). The controller, vibrator and signature-file filters live
  in `core/filefilters` (`SweepFilter`, `fileRowMatches`, `hasFileRows`).
  The tick is `Settings.files.listSignatureFiles` and costs no scan. `core/sweeppairs` pairs a `.dat`
  and a `.vib` by time (`pairSweeps`, pure, O(n log n); the list's pairs are made again on the UI
  thread when a signature entry is added, removed or changed) and searches for the partner of a file
  opened alone (`findPairWork`, a background job, `mkPaired`). `ckOpenPair` shows the partner in the
  same panel; a `.vib` open is given its `.dat` (`SignaturePair`). "Follow the latest" takes a
  signature file by its trigger (`followKey`), a stopped `.dat` by `followable`. The options of
  Reopen with options are `OpenChoice.signature`; "every file of this listing" is
  `AppState.sigChoices` (this run, this listing). Page Down after a one-record sweep asks the Files
  window for its next file (`PanelOutput.stepFile`): the table's order lives in `ui`.

## Display scale under Xwayland

On Linux under Xwayland, `platform/waylandscreens` asks the compositor for its output
names and logical sizes over a private, nonblocking Wayland socket. The program waits
at most 100 ms for the initial exchange before it makes the first window. The event
loop reads a bounded batch each pass, including with the main window minimized, and
completes an exchange that takes longer. An error, a closed socket, or 10 s without
an answer during the exchange ends the connection with one message, which holds the
text of the compositor's own error. New object numbers go out in the order of the
requests without a gap, because libwayland-server refuses any other.

`ui/imgui/dpi` matches SDL displays by connector name, ignoring an SDL size suffix
after a space. A single X11 screen and a single output are paired whatever their
names, also when the X server is not the session's Xwayland (Xvfb, Xephyr or a VNC
server started from a Wayland session). `SDL_VIDEO_X11_SCALING_FACTOR` overrides the
scale this gives.
Where SDL reports 1 or echoes `GDK_SCALE`, the UI uses the ratio of the longer X11
pixel side to the longer Wayland logical side, rounded to 1/120. A live change must
stand for 250 ms because the two sizes can reach the program in different frames.
When a match disappears, the display keeps its last accepted ratio or uses SDL's
scale. Other video drivers use their SDL scales.

After the SDL backend updates its monitor list, the frontend supplies these scales
to ImGui before it creates viewports. The same scale feeds each viewport and the
physical display scales. The main display's changes also update the style, icons
and status bar.

During the settling interval, `dpi` keeps each native window's earlier pixel
rectangle. If the desktop left that rectangle in place, the frontend asks SDL
for the new size and position together, relative to the output's X11 corner.
The request is fitted to the usable area, and windows brought in onto one spot are
set a title bar's height apart. The original geometry, in points from the screen's
corner, is retained until the window is seen elsewhere than where it was or, within
one point, where it was asked to go. A screen's first scale asks for nothing, except
for a main window that opened at its default size (`MainPlace.fromPoints`). A detached
viewport takes its new scale without ImGui's automatic geometry scaling for that change,
as does a main window that keeps its pixels.
Maximized and full-screen geometry belongs to the desktop. A hidden or minimized
window, or one with a mouse button held, is checked again before a deferred
request. The layout's off-screen check runs after the scale change.

## Windows: what makes the window look native

There are two parts, and both are needed. SDL and GLFW cannot supply the first.

- **Compile time** (`platform/winres.nim`, already in place). It embeds `res/viewSEG.exe.manifest`:
  - Common Controls v6: visual styles for native dialogs, menus and the tray menu;
  - per-monitor DPI v2;
  - the Windows 10/11 `supportedOS` entry;
  - UTF-8 code page and long paths.

  It also embeds the icon `res/viewSEG.ico` as resource 1 and version info taken from
  `viewSEG.nimble`, and links the GUI subsystem so no console window opens.
  - It works with MinGW (`windres`), MSVC (`rc`) and zig (`zig rc`).
  - The maintainers' Linux container includes zig for `nim winRelease`.
  - `-d:console` keeps a console for debugging.
- **Run time** (`ui/imgui/shell` for what SDL3 provides, `platform/chrome` and
  `platform/trayguard` for the rest, `ui/imgui/frames` joining them; details and what to
  check on a Windows machine: `windows.md`). On every window, including each ImGui
  viewport window (the backend's `Platform_CreateWindow` is wrapped), and again when the
  theme changes and after each settings change SDL answers with the system's dark mode
  (each window subclassed, `SetWindowSubclass`), `platform/chrome` sets these DWM attributes
  from the theme, by Windows version (`RtlGetVersion`):
  - `DWMWA_USE_IMMERSIVE_DARK_MODE` (20; 19 before 20H1) as the theme's mode;
  - on Windows 11, caption, text and border colours (35, 36, 34) and the corners (33):
    round on the main window, square on the frameless viewport windows, which draw their
    own;
  - not `DWMWA_SYSTEMBACKDROP_TYPE` (Mica): the client area is painted opaque, so it
    could show only under the caption colour.

  It also gives framed windows their icons at the DPI's exact sizes (`WM_SETICON`;
  SDL's class icon is one size scaled), with the hints
  `SDL_HINT_WINDOWS_INTRESOURCE_ICON` and `..._ICON_SMALL` set to `"1"` for SDL's own.
  - Tray: SDL3's tray API (`shell.showTray`): Show viewSEG, Open file..., Quit, and
    minimizing to it as a setting. In SDL 3.4.x on Linux it uses AppIndicator through
    GTK. On Windows `platform/trayguard` removes the icon on an unhandled Nim exception
    or a fatal signal delivered to its handler. A worker fault that bypasses the
    handler can leave a ghost icon.
  - Dialogs: `SDL_ShowOpenFileDialog` (since 3.2), which uses the native dialog on
    Windows (`IFileDialog`) and XDG portals on Linux.
- **Linux:** a `.desktop` file plus hicolor icons for the launcher. The window icon comes
  from `SDL_SetWindowIcon` (embed a PNG with `staticRead`).

## Threads

How rule 3 maps onto parseSEG (0.11) and processSEG (0.4). The contracts come from parseSEG's
`docs/guide/viewer.md` and `getting-started.md`, and from processSEG's `docs/integration.md`.

| Thread | Created and owned by | Runs |
|---|---|---|
| UI (main) | `src/viewSEG.nim`; `initAppState` marks it | The frame loop: drains the inbox once per frame (`drainInbox`), applies `Command`s to `AppState` (`apply`), hands the files it lets go of to the closer, and makes every OpenGL call; it reads no header and no sample from a file (a trace's headers for an agent are read on a job: Network drives, below). See [Frame pacing](#frame-pacing) for display refresh and idle drawing |
| Interactive jobs | `core/jobs`: a runner started by `initAppState`, with its own queue | Short work the user is waiting on: open and index, an open file's positions, survey files read, `ensureKeys`, survey joins, sorts across files, an opened file's quick identity and what is remembered about it (`identifyWork`), the File memory window's listing, a file's edits exported |
| Background jobs | `core/jobs`: a second runner and queue | Long work: an opened file's hash of every byte (`fullHashWork`), whole-file columns, QC passes (an open file's records against the loaded relation file, `checkWork`), folder scans, the listed files' shots (`shotsWork`), the map's planned spreads (`spreadWork`), the record shown for the map's filters (`recordQcWork`), brute stack, conversions, exports and patches, queued workflows |
| Disk | `core/diskio`, started by `AppState.logTo` | Writes the program's own files: appends the session log and this run's messages file in the project's Logs folder (making their lines from the log's entries), replaces settings and layouts atomically (a temporary file, flushed, then renamed), prunes old logs; lists the layouts; reads the documents the user imports and makes their NIF tree; failures come back as log messages |
| Records store | `core/records/storethread`: started by `rememberFilesIn`, stopped by `shutdown` (what it was handed is committed first) | Owns every connection to a records database (`core/records/schema`): opens them (it may wait on a busy file), runs lookups and writes in request order with interactive requests before bulk chunks, commits the writes of one turn as one transaction (a savepoint for each request, edit writes in order with their own expected revision) and a job-table write as its own, answers through the inbox (`mkRecords*`) or to a job thread that `ask`ed with a deadline, and about once a second reads `data_version` to report what another connection changed. No `Database` or statement leaves it |
| Folder watch | `core/watch`, started by `AppState` when a listing or an open file needs it | Looks at the folder listed and at the open files about once a second (names, then `stat`; the first 4 KiB of new files and changed survey or unknown files), and posts what changed (`mkWatched`); never opens what is not a regular file |
| Panel reader | `core/reader`, one per trace panel, started when the panel first shows a file | Owns that panel's `Prefetcher` and the samples it last read; applies the trace filter, sorts the traces in the layer's order (`core/sorting`), applies the file's edits, runs the layer's filters and the display pipeline on each chunk on its own `ProcessPool`, cuts the tile and posts it; once no view waits, works out the record's level asked for (`askLevel`) from the samples of the record's first request, which it keeps apart |
| Agent server | `remote/server`, started only when agent control is turned on | Accepts MCP clients on the socket, reads and frames their messages, answers the handshake and tool and prompt discovery itself, serves prompt text, queues tool calls for the UI thread and writes the answers it is given; never reads or changes `AppState` |
| Headers reader | `core/inspector`, started by `AppState` when the Headers window first has something on screen to read | Reads what the Headers window shows of the files' bytes: a SEG-D record's headers (`recordHeaders`, `copyBytes`), the chosen traces' header fields (`traceHeaders`) and samples (`readTraces`, then the edits, the plot's filters and the display pipeline when shown as displayed, its own `Workspace`), and posts them (`mkInspected`); newest request wins; a `stat` of each file first, and every read marked (`fs.mappedRead`): one stuck in a drive is left for a new one (Network drives, below) |
| Spectrum reader | `core/spectrumreader`, started by `AppState` when a spectrum is first asked for | Reads the traces the spectrum windows (the FFT windows, the live Spectrum panel) are of, through a prefetcher of its own, keeps their samples as decoded (up to 128 MiB, of the file read last; let go when no spectrum window needs them), and computes their spectra raw (each trace with its own filter) and through the plot's filters (processSEG's `SpectrumPlan`, a filter plan on whole traces); one request per window, the newest wins, one given up between blocks of traces when a newer comes (unless it has been served 60 ms: then it is finished, so a window asked faster than it is answered still shows answers) or its window closes (one computed whole is posted all the same); posts `mkSpectrum`. A `stat` of the file first, each read marked (`fs.mappedRead`): one stuck in a drive is left for a new one, as the Headers reader is |
| Prefetch workers | parseSEG: `newPrefetcher(workers = n)`, called on the panel thread | Decoding only; joined by the prefetcher's `close` |
| Pool workers | processSEG: a `ProcessPool` per panel reader (half the cores, at most 4 workers), made by the reader the first time it processes and ended with it; and one per first-break run (`core/firstbreakjobs`: half the cores, at most 8), made for the run and ended with it | The rows of the reader's `pool.apply` (the filters, the display pipeline). One pool per reader, not one for the program: a pool runs one job at a time, so panels would wait for each other, and a reader stuck in a drive that does not answer outlives the program's state (it is left to end on its own), so a shared pool could be destroyed under it. QC passes will get pools of their own (`pool.pickInto`, `pool.traceAmplitudeInto`) |

### Frame pacing

The main window uses vsync when it is the only window shown. While a panel, plot, menu or
tooltip has a viewport window outside it, the main context uses swap interval 0. This lets
the outside windows keep drawing when the main window is covered. The frame loop waits until
one refresh period has elapsed since the last frame started. It uses the fastest display
showing a window, with 60 Hz for a display that reports no rate from 20 to 1000 Hz. A slow
frame starts the next period from its actual start. Closing or redocking the last outside window
restores vsync. An interval SDL refuses is tried again each frame, and the deadline stays until
vsync is back.

**Window > Draw less often when idle** adds an interruptible wait after about half a second
without activity. The refresh deadline includes time already spent waiting for idle work.

### Jobs

`core/jobs` runs everything that blocks, apart from a panel's own reads, in three lanes,
so the wait the user notices is never behind a long job.

- **Lanes.** Each lane has a runner thread and a queue; within a lane jobs run one at a
  time, in queue order. The interactive lane is for what the user waits on; the
  background lane for the rest; the lane of hashes (`jlHashes`) for files read whole to
  confirm their identity (`fullHashWork`), which take seconds locally and minutes on a
  share, so that QC checks, shot lists and spreads never wait behind one (the Jobs
  window calls it background too); the lane of peeks (`jlPeeks`) for a file's first bytes
  read for what its headers say (a survey file's units) and for the coordinate-system
  chooser's grid folders. Startup builds the ordered paths in memory. The chooser
  checks them on the peeks lane. Survey and underlay jobs get the same ordered paths and
  check them when they build a coordinate transform. The frontend takes the chooser's replies
  even after it closes and puts a late creation refusal in Messages. An unresponsive drive
  holds up other peeks until the lane continues alongside it (`StallAfter`, 3 s). Opens and imports have
  their own lanes.
  The Jobs window calls peeks foreground work. Background work uses its own processSEG
  workspaces so it cannot stall a panel.
- **Item batches.** A job whose work is many independent items (the files of a folder
  report) runs them as a batch: `parallelItems` (`core/jobs`, the loop in `core/itempool`)
  runs items `0 ..< n` on the job's own thread and the workers of one pool shared by every
  lane (`setItemThreads`, 1 to 8 threads per batch, the job's thread included; 1 is the
  reference: no worker starts and the items run one at a time), and hands their outcomes
  to the job's `take`, on the job's thread, strictly in item order, so a result is the same
  whatever the number of threads. One leaf lock guards the pool and its batches (nothing is
  acquired under it, and no cancel or progress hook runs under it); an item is handed out
  only fewer than `window` items beyond the next to take and fewer than `maxInFlight` run
  (and, given per-item costs, under a `budget`), so the memory of a batch does not grow with
  its items; every wait is in a predicate loop and every wake-up is a broadcast. A batch
  returns only after every item handed out has come back, whatever ended it (a cancel, a
  raising `take`, a Defect in the job's own item), so the files the job's spec names stay
  held for its items. An item is a `nimcall` with no environment that reads the job's
  arguments through a `ptr`, copies no `ref` or closure out of them, returns plain data
  (checked at compile time: `plainData`) and sees the cancel and reports its own fraction
  through its `ItemContext`; an exception it raises arrives at `take` as an `ItemFailure`;
  a batch started from an item is a Defect in every build. The workers start on the first
  batch that needs them (never once `Jobs.stop` began), clear their ORC cycle roots after
  each item, and are joined by `stop`. The models are `docs/models/itempool.nif` and
  `docs/models/itempoollanes.nif`; `tests/titempool.nim` runs the pool under many shapes.
  The vibrator QC of a folder (`core/vibfolderjobs`) is the first caller: one item per
  file, `FolderRow` out, the rows' words added in `take`, the files' sizes as costs under
  a 256 MiB budget; `tests/tvibfolderpool.nim` holds its table equal on 1 to 8 threads. The
  Missing traces scan (`core/missingjobs`) is the second: one item per file (open for its
  keys, tell its side, check its gathers), `MissingFile` out, added to the scan in file order
  in `take`; `tests/tmissingpool.nim` holds its report and CSV equal on 1 to 8 threads.
  Trace quality (`core/qualityjobs`) also takes one item per file. It passes the open recording
  to `core/qualitysamples.measureSampleBlock` for amplitude measurements and trace read errors.
  The job assembles the measurements across block boundaries for each gather's weak and noisy tests.
  Given job count inputs (`JobCountScan`), each item also turns its gathers into job observations
  from the same open recording and sample blocks (the shot's X calls found on the item's thread),
  and the job's thread feeds them, in file order, to one `jobcountrows` build for the whole
  selection, fold included when a grid is given. A receiver split over several files is then one
  receiver. The report is the same with or without them; a mixed selection gives no rows.
- `core/app/cmpgathers` starts the CMP gather job and keeps the fold map's grid. The job
  borrows the loaded station tables until its work ends, joins them with the relations on its
  own thread, and frees that geometry when it returns. Nothing is made before the first `cmp
  gather`. The first job after the survey or the project's bin sizes changed lays the grid,
  posts it (`mkCmpGrid`) and checks the labelled bin. Each subsequent job checks its own bin.
  The survey signature and both bin sizes must match to reuse the grid at submission and to
  open an answer in the panel. A stale answer is released with one explanation in Messages.
  One gather job runs at a time: `gatherRuns` in `core/flows/geometry` answers for both kinds,
  and a receiver or CMP request is refused while it holds. Closing or switching the project
  cancels and forgets the job of either kind, and its late answer opens nothing.
  Both gathers use `surveyWait` in `core/flows/geometry` to wait for the survey from the first
  check of the project's stored files through loading, import or update. Their flows
  register the in-memory records and bind source keys to edits and picks through the same code.
- A SEG-D record written from trace keys has one source. `core/recordsource` gives an auxiliary
  trace that states a source the one of its record's seismic traces, in the keys handed to the
  writer. The correlation job and the Output job call it; a slice holds no auxiliary trace.
- The CMP gather job (`core/cmpgather`) scans joined keys on the item pool and collects one
  survey fold bin in memory, keeping source trace indices and kill marks. On a line or a grid
  it sorts by unsigned distance between the source and receiver after the join and any station
  moves. It ignores header offsets and uses the project's unit, which the gather header names.
  A midpoint can place a trace in the bin even when an endpoint is missing. Such traces have
  no offset, come last and are counted in the summary. Ties keep file and trace order.
  The first kept trace sets the time axis. The job checks each candidate's interval against
  that axis, even within a file. It reads only the needed prefix of an unshifted trace and
  keeps the original time span. Each file supplies at most the trace limit in candidates
  before these checks. The time axis and in-memory file use `GatherAxis` and `gatherSession`
  in `core/receivergather`.
- The brute stack job (`core/brutestack`) uses the same survey join, midpoint bins, component
  selection and kill rules as the CMP gather. It takes one inline, one crossline or the
  whole 2D line, with explicit RMS time–velocity pairs and a stretch mute. A header pass
  chooses the first usable sample interval and time grid, sizes the window from compatible
  traces, and checks the estimated peak against the budget (1 GiB by default) before decoding
  samples. The peak is the larger of two sums. While a file stacks, it is processSEG's kernel
  estimate, the file's trace index, picks and selections, and the scan of the next file. In the
  header pass, which reads every listed file, it is one scan and the picks of the file before.
  A scan holds the trace index and the larger of its picks and what the survey join holds: its
  copy of the keys and its list of traces the survey does not place. Aligned starts
  extend the window, and an unknown start counts as 0 ms. The job reports traces with
  incompatible timing and files it cannot read, including multiplexed SEG-D that needs
  a demultiplexed copy.
  A survey in degrees, arc seconds or DMS is refused before any file is read. Metres, feet
  and a unit not given are written as the section's measurement system. The summary counts
  a stacked trace once when it is using a header position for at least one missing station.
  A station move can supply the position for a missing receiver.
  The summary counts listed files that contributed no trace. It names up to five in list
  order, with the first error line from parseSEG when one is available. A recording that
  changes or is cut between the header pass and the end of its sum fails the job. The
  failure names the recording and no section is written.
  The item pool scans the next file's keys while the job stacks the current file. One
  accumulator adds files in list order, so changing the worker count preserves the result.
  The stack applies kills, reversals and whole-sample shifts, a positive shift moving the
  trace later as in the display. Traces with their own filter go into the stack unfiltered,
  after the other traces of their file, and are counted in the summary once they are added.
  In each of these two groups the traces at their header's position go in last.
  When any bin has fold, processSEG's `writeStack` writes one SEG-Y trace per bin in order,
  with the bin numbers, positions and start time from the stack keys and the maximum sample
  fold. Empty bins have dead traces. When SEG-Y rounds the start, the summary gives both
  the exact and written times. It identifies a centre at (0, 0), which the reader treats
  as an unknown position. The caller supplies the output folder and a file name stem
  giving the line and velocity. The job creates the folder, writes a private part beside
  the destination, then moves it to the first free name (`stem.sgy`, `stem 2.sgy`, …)
  without overwriting another file. A cancel during the write takes effect before
  publication. A failure or cancellation removes the part. The reply gives the summary
  and a path to open as an ordinary file. With no fold the path is empty and no file is
  written.
- **A job** (`JobSpec`, `JobInfo`) has a title in plain words, a lane, a state (queued,
  running, done, failed, cancelled), progress (done of total, a phase label), and the
  files it reads or needs to itself. Queued jobs can be reordered. Cancelling a queued
  job keeps its row. Removing a waiting project open or grid count drops its row.
  Both deliver a cancelled ending. The queue checks removal eligibility and decides
  the outcome under its lock. A running job can be asked
  to stop, and finished jobs stay listed up to a history limit. A job submitted with
  `cancellable = false` (such as closing a file) can be reordered while queued if it
  is unordered. Before a job calls `commit`, its owner can still cancel it during
  teardown or replacement.
- **What a job is given.** A job's work runs on its lane's thread and is dropped there, so
  it holds no `ref` the UI thread also holds: it is given values and addresses, and the
  submitter keeps what it gave by address (`holdRef`) until the work is back. Every proc
  that makes a job's work carries `{.jobMaker.}` (`core/jobs`), which stops the build when
  a parameter's type holds a `ref`, a closure or a closure iterator, a `var` parameter
  included; it reads each type as the compiler finally has it, a generic instance by its
  own fields. Two things are by design: an address (`ptr`) is not followed, so what it
  points to is the submitter's to keep alive; and a shape of type the check does not know
  stops the build with a sentence that says so, rather than passing. A maker whose
  work still holds a `ref` the UI thread holds is marked `{.jobMaker: shares(name).}`,
  naming each such parameter, and those names are `SharedRefRows` in `tests/tjobrefs.nim`,
  a list that only shrinks. A parameter not named there is refused, and so is a name that
  holds no `ref`. Every other maker takes addresses and values.
- **Files.** A job does not start while a running job, or a job queued ahead of it in its
  lane, uses one of its files in a conflicting way: reading is shared, exclusive use is
  not. A job that must wait does not hold up the jobs behind it that need not.
- **Holds.** A reader that is not a job, such as a trace panel's thread, holds the file
  instead. The UI thread takes a hold before it hands the reader the file, and the
  reader calls `release(path)` once its prefetchers are closed. A job that needs the file
  to itself (a close, a join) does not start while the file is held, and `hold` is
  refused while such a job is queued or running, so readers cannot keep it waiting.
  For a panel, `holdWithBlockers` records every blocking job ID under the same lock,
  including abandoned work still running. If only pending closes blocked the panel,
  it waits quietly for the close to finish and the UI thread to retry the read.
- **Progress and cancel.** The work gets a `JobContext`: `progress(done, total)` returns
  false once a cancel is asked for, so it serves as parseSEG's `Progress` callback;
  `checkCancelled` raises `JobCancelledError`. Work that returns is done; work that raises
  is failed, or cancelled if a cancel was asked for first.
- **Wake-ups.** Every change that can let a queued job start (a submission, a job
  finishing, a removal, a move, a cancel) wakes every runner.
- **Results** go to the UI thread through the inbox (`core/inbox`): `post` from any
  thread, `drainInto` once per frame, which only swaps two buffers under a lock.
  `drainInbox` takes the finished jobs first and then the messages, so a job's messages
  are always taken in no later than its end.
- **Stop.** `shutdown` (or destroying `AppState`) waits for survey work to finish.
  It then cancels the other queued jobs, asks the other running jobs to stop and waits
  for the runners until a deadline; one held by a drive
  that does not answer is left (Network drives, below). Work must notice its cancel.
- **What the user sees.** The status bar shows the job the user most likely waits for
  (`view/jobstatus`); the Jobs window (`view/joblist`) lists the running, queued (in each
  lane's order, with up and down) and finished ones. Ordered survey steps appear
  without individual controls. `ckRemoveJob` cancels removable
  project opens and grid counts that are waiting, and delivers their endings through
  `takeFinished`. The Waiting bin passes `queuedOnly` to preserve a job that has finished
  meanwhile. Other waiting jobs stay listed for both the window and agent commands.
  A background job that ends (done or failed) usually leaves a `Notice` (`AppState.notices`,
  the newest 20) that the frontend
  shows for a few seconds; a listing of the file list does not, the list shows it, and
  neither does a job the program started itself (`JobSpec.auto`: the records' check, the
  prepared next file) that went well: its failure is still said. Jobs that raise
  `ReportedJobError` leave the error message to the operation. The job keeps its
  failure reason. Its subtype `RefusedJobError` also sets `JobInfo.refused`, so a survey
  match can roll back the whole selection independently of the wording. A file whose traces are
  all auxiliary (`Session.noSeismic`) is neither matched to the project's survey nor
  checked against a survey, and takes no part in `unitsDisagree`.

**Open and close.** An open is an interactive job that reads the file; its session comes
back as an `mkOpened` message, and `AppState` gives it a `SessionId` and the survey-wide id
of its first trace, logs parseSEG's diagnostics, and shows its first gather in the main
panel. The job reports progress ("indexing", or "reading the index cache", then "reading
the records and headers") and stops at its cancel: parseSEG's walk stops at the next
progress call, and a cancel that comes after the walk still closes the file on the job's
thread and posts nothing. A close takes the file out of every view at once, cancels the
jobs that use it, and queues a close job that needs the file exclusively; when that job ends (after every job that read
the file, and every hold on it), the UI thread hands the file to the closer's thread
(`core/closer`, Network drives below), which posts `mkClosed` once it has let that mapping
go. One release takes the oldest released closing entry of the path out. Messages says
"Closed" only when that close was explicit, no closing entry of the path is left, and
no open or prepared session holds it and no open or prepare job for it is in flight.
The same rule applies at quit. The analysis and FFT readers discard queued requests
and release their file holds before reporting that their threads have stopped.
A file can always be opened again. If it is opened
before its release, it stops counting as closing when that release is taken, and that close
says nothing. The close job cannot be cancelled or removed: until it has run, a job may
still be reading the file. Paths are made absolute and normalized when a file is opened,
so two names of one file are one path.

**The file list** (`core/filelist`). `ckBrowse` lists folders or files: a job on the
background lane (`filejobs.scanWork`) reads each folder's names, puts them in natural order
("shot2" before "shot10"), reads the first 4 KiB of each file to tell SEG-Y, SEG-D and
SEG-2 apart (parseSEG's `detectKind`), and SPS (S, R, X) and SEG P1 survey files
(`core/filekinds`), and posts what it found in batches (`mkListed`), so
the list fills as the scan goes and no file is opened. Survey files are listed as what
they are. Stepping through the list passes them by. Clicking a survey row or pressing
Enter or Space on it passes its path through `FileListOutput` to `JoinUi.offer` for preview
in Import survey; a row on the map or being loaded sends `ckLoadSurvey` instead, which reads
it again only if it changed. For each `ckBrowse`, `core/app/namedfiles.nim` starts an interactive
job that reads the first 4 KiB of each named regular file with the same `sniff` as
the scan. It sends the survey paths in selection order and their destination in
one `mkNamedSurvey` message. The job ID ties the reply to the original survey
admission check. Window selections go to Import survey. Startup and agent requests
load those files directly if admitted. A single drop starts the same probe alongside
the project check. The resulting listing skips a second probe. Replacing a listing
leaves the probes alone. Files' Refresh uses `listOnly` to repeat the scan without
a probe. A change of project cancels all pending probes and the drop check, ignores
their queued replies and clears the pending request to show the first seismic file.
Creating the first project keeps that work. Survey files inside a named folder stay
listed until a row is chosen.
What is not a regular file (a named
pipe, a socket, a device) is counted and never opened: opening a named pipe waits for a
writer, which would hold the scan, the background lane and the quit. One file named alone stands for its
folder. The first batch of files also names the folders inside the folders listed
(`FileList.subfolders`: hidden ones left out, natural order). They are not entries, so nothing
that takes the listed files takes them; the Files window draws them as rows above the files,
and the agent's `fileList` does not name them. For a seismic file, `ckShowFile` replaces the
one in the panel. It does so at once when the file is open, or through an open job for that
panel. When the panel has shown it, the file it showed before is closed unless another
panel shows it, so stepping through a folder keeps one file open and the index cache makes
stepping back quick. A file chosen while
another is still opening cancels that open (if it comes all the same, it is dropped). The
next file is shown at the scales of the one before (`zoom.carried`), with the same display,
order and display header. `FileList.chosen` is the file the main panel shows or is
opening; the frontend's file table (`view/filetable`) filters, sorts and steps from it.
The list notes each change of its entries (`FileList.changes`: a batch added at the end,
an entry added, changed or taken out), and the table follows them in the rows it has, so
a batch, or one file that appears, costs a pass over the rows instead of a sort of a
folder of 100 000 files.

**Watching the folder** (`core/watch`). When a scan is done, its last message carries every
file it looked at (`listLooked`), and the folder's watch, a thread of its own, starts from
that: about once a second (`WatchInterval`; ten looks' time when a look is slow, as on a
network share) it reads the folder's names and `stat`s each file, and posts what changed
(`mkWatched`): a seismic file that appeared (a file being written is too short to tell at
first, so an unknown file is sniffed again when it changes), one whose size
or time changed since the look before (`changing`), one that stopped changing, one that
went. The watch also sniffs a changed survey file again. Its row takes the new type,
even when unknown, and still receives the steady and removal notices.
A signature file whose header could not be read is read again on a later look, not
more often than the interval, until that read succeeds. No operating system notification
is used, so it works the same on every system and on shares. A folder that cannot be read
is said once and keeps its list. It is its own
thread, not a job on the background lane, so a long background job (a QC pass) never
holds it up and the Jobs window is not filled with looks; its `stop` waits until a
deadline only, so a share that hangs a look cannot hold the quit. `AppState.takeWatched` updates
the entries: a new one is marked `isNew` until it is shown, one that changed is
`fsWriting` until a look finds it the same, one found cut short when opened is
`fsShort`. With **Follow the latest** (`Settings.files.followLatest`), the newest file
that is new and steady is shown in the main panel, once, through an open made with
`whole`: if parseSEG finds it cut short (a `truncated` diagnostic), it is not shown (and
not cached), and it is tried again once it has changed. Without it, nothing moves: the
plot stays on the file the user chose.
**Include subfolders** (`ckSubfolders`; `Settings.files.subfolders`, or the project's `includeSubfolders`
while one is open: `AppState.includesSubfolders`) makes the scan (`scanWork(recursive)`, `treeNames`)
and the watch (`watch(recursive)`) go through every folder below the one listed: hidden folders and
folders that are symbolic links are not entered, at most `MaxTreeFiles` files are looked at (a
cut tree is `FileList.capped`, and the watch then takes nothing it does not see for gone), each
entry's `folder` is its path below the folder listed, and the table's Folder column (`fcFolder`) and
the name filter use it.

**An open file that changes on disk.** The watch also looks at the open files
(`watchOpen`), and `AppState` compares each with its size and time when it was opened
(`Session.size`, `modified`: the time is taken before the open and the size after it, so a file
changed during its open is opened once more when it has settled). One that grew or was written again is let go of and opened
anew once it stops changing, in the same panels, at the same record and scales, with the
same layers (`closeSession(keepLayers)`, `Reopen`); one that is shorter is let go of at
once, since reading the map past the file's new end ends the program (SIGBUS), and shown
again once it stops changing. Size and time do not tell everything: a file that was gone at a look
and is back is opened again at the first look that finds it steady, also with the size and time
it had (`DiskMark.dmUnread` in `AppState.onDiskSaid`). So is one that a look during its open
found gone or other than the open has it (`Pending.looks`). That open walks the file and writes
its index cache anew (`renewIndex`), and a file prepared unseen is let go of when it goes or
changes. A file replaced or rewritten between two looks by one of the same size and time is not
noticed.
An unlisted file is forgotten when it leaves the open-file watch. Closing and quickly
showing it again does not report it missing on disk.
An open file in a listed folder that cannot be read for a while (a drive that went) counts as
gone; its row in the list stays.
A panel's wait (`AppState.reopens`) lasts until the file is open again
(`adoptOpened`): an open that fails, of a file left empty say, leaves it, says so in Messages
once, and the file is tried again each time it has changed and is steady. A change seen while
that open runs drops the open, which may have read what was there before (`waitAgain`); a
reopen with options runs on, and the watch reports the file again after it. The wait ends
without the file when the panel shows another one (`show`), the user cancels the
open, or leaves the project. A steady file never comes back in front of another file that is
being opened for the same panel (`showAgain`, `otherComing`): its wait is marked `behind`, and
`resumeReturns` carries it out if that open ends with nothing shown.
The Seismic window keeps its gather through the wait, the open and Retry.
The Aux window follows Seismic through `followAux` and has no wait of its own.
The panel's reader also `stat`s the file before each read
from it, and reads nothing of a file shorter than it was opened. What remains (POSIX
only: Windows does not let a mapped file be cut): a file cut short by another program
while a read of it is under way still ends the program; only reading the samples with
`pread`, or a guard around decoding, in parseSEG, removes that. Edits made on a file are
bound to its content and stamp; when the file is opened again changed, they leave it
(`detach`, "What is remembered about a file" below): they stay remembered for the content
they were made on.

**Network drives** (`core/filesystem`). A drive can answer slowly, stop answering for
minutes, or go away while a file is open; the window must stay alive, say what it waits
for, let the user go on, and quit.

- **The seam.** Every file-system call `core` makes goes through `fs` (`fs.getFileInfo`,
  `fs.walkDir`, `fs.open`, `fs.readFile`, `fs.moveFile` ...: the `std/os` calls of those
  names, behind a hook), and `fs.mappedRead` marks where parseSEG reads a seismic file's
  map (each step of the open's walk, each chunk a panel's reader takes, each read of the
  Headers reader; header blocks alone, `headers = true`: the file's own read with its
  open, a record's, a trace's), which cannot go through it. `fs.now` is the clock the waits on drives are measured with. Tests install a
  hook (`tests/utils/faultyfs`) that makes chosen paths slow (it moves `fs.now` on), hang
  (it blocks until released), fail (EIO) or wait for a round trip the test grants, and
  that keeps every call made on the UI thread. A close (`fs.closeChecked`) is `foClose`,
  seen after the file is closed, and a failed close raises `IOError` with the words a
  full disk's close uses; it is not a write, so a fault that did not name a close does
  not fail one. `tfilesystem` checks that no module of
  `core` calls the file system past the seam. A step that reads no file but takes long
  (a join's) is held the same way by `core/jobs`'s job hook (`setJobHook`, called at each
  phase a job names; `tests/utils/steps`), and `tstragglers` runs the quit with such a
  thread left, under AddressSanitizer. Outside it, by design: the program's own
  assets (themes, fonts), `platform/paths`' probe of its folders at start, and the
  settings, read once before the main thread becomes the UI thread. The project open job
  reads the project's window layout.
- **The UI thread never touches a drive.** Free space of a write is asked on the job, through `platform/diskspace` (the number is passed in; `core` does not call `platform`). Paths are made canonical without the disk;
  the folder listed last is listed again at start by the listing (a folder gone is said
  quietly); the layouts are listed on the disk thread; a settings reset's backup gets its
  free name there; the folder's watch makes no call under the lock the UI thread takes;
  native dialogs run outside this thread (SDL). Each picker starts its own start-folder
  probe on a worker, even while earlier probes are still waiting on a drive. The UI waits
  up to one second, then falls back to the explicit location or the system default and
  discards any late reply. The locks the UI thread takes (the inbox,
  the jobs, each reader's, the watch's, the disk thread's) are never held over a call.
- **Nothing waits for a stuck thread without a bound.** A running job beats as it
  reports (`progress`, `setPhase`); one silent for `StallAfter` (3 s) does not answer
  (`notAnsweringFor`). `Jobs.tend`, each frame, gives its lane a new runner when work
  waits behind it (it runs on, and its result is taken), and abandons it once cancelled
  and still silent (or after `CancelGrace`): listed as cancelled at once, its result
  dropped, its files held until its work comes back, so nothing it reads is closed under
  it (`docs/models/jobsabandon.nif`; a job that names no file, a listing, is abandoned
  alike: its runner knows it by a flag, not by its holds). What else such work reads in
  place (the relations a record check reads) is kept until `Jobs.workingOn` says the work
  is back. A step that must not be left halfway commits to its end (`JobContext.commit`:
  a join's change of the keys). A panel's reader beats per chunk; a reader silent
  for `StallAfter` is left when its panel is given something else, or on Cancel, and a new
  one takes over; its late tiles answer an old request and are dropped. The Headers
  reader (`core/inspector`) beats before each call, naming the file; one silent for
  `StallAfter` is left (`leave`, kept in `leftInspectors` until it ends) when the window
  wants another file read, and a new one reads it; a request on the stuck file waits for
  it. Its late answer is older than what was taken since, and dropped. Every thread's
  `stop` waits until a deadline; `AppState.shutdown` asks them all at once and waits for
  them together at most `QuitWait` (0.8 s); a thread left keeps its memory, and the open
  files and relation files it may read, to the end of the process
  (`docs/models/jobsquit.nif`). The disk thread is waited for longer, so that what the
  user set is not lost to a slow disk or a loaded machine: the settings and the window
  layout (written a second after they change, `SaveDelay`) are handed to it at the quit
  before what waits there, and it is waited for while it goes on writing, up to
  `DiskQuitLimit` (5 s). A write to a drive that does not answer is left as before, after
  `QuitWait`: before each task the thread looks at the task's folder (unless a task ended
  there before), and a task whose folder has not answered is the one given only
  `QuitWait`; a slow write to a folder that answers is waited for. While the thread is
  held so, a helper thread of its own writes the settings and the layout, so a drive
  that held the thread since before the quit (a session log on a share) does not keep
  them from their folder. What was not written is said (the log, and standard error, as
  the window is gone). Meanwhile the window goes on drawing: past 150 ms of waiting it
  shows only "Saving the settings and the window layout..." and takes its events
  (`shutdown`'s `tick`), so a slow save is seen and the desktop does not take the window
  for one that hangs (hiding the window at once was tried: a slow or abandoned save was
  then not seen at all). A frame that fails is the last one drawn in that quit; the wait
  for the disk goes on, and the message is not shown again. The thread's memory follows the same
  rule as the others' (freed only once it has ended), so the model is unchanged. A reader left earlier (Retry, Stop, another file) is none
  of the panels' readers: the holds still taken (`Jobs.holdsLeft`) count it as left too.
- **What the user sees.** `AppState.waiting` (a panel: an open or a read not answering,
  or a file that cannot be read now, `mkUnread`) and `listingWait` (the listing, or the
  watch's look, not answering), worded by `words`; the plot and the Files window show them
  with Cancel (`ckCancelJob`, `ckStopReading`) and Retry (`ckRetry`: open again, read again
  with a new reader, list again with a new watch). `headersWait` (the Headers reader not
  answering) is a line above the Headers window's tabs, which keep what was read; a read
  the drive fails is said in the tab (the trace's or the record's problem), and the file's
  own headers that its open could not read in the Summary.
- **Agent control's socket** (`remote/server`) is made, and at the end removed, on threads
  of their own: finding the default socket writes a probe in the program's folder, and the
  socket is made there, a folder that may be on a share. Turning agent control on waits
  `StartWait` (0.5 s) for it, then says the folder does not answer yet and takes the
  server in a later frame; turning it off, and the quit, wait 0.2 to 0.5 s, then leave the
  removal to its thread. These calls are on a socket and its folder, outside `fs`.
- **Files are closed off the UI thread** (`core/closer`): a close can wait for a share,
  and parseSEG 0.11 unmaps and closes under one lock of its own, so one stuck close holds
  every other open and close (an open then says it does not answer). `AppState` hands a
  file it lets go of (after its close job, or one never handed to a reader) to the
  closer's thread, emptying its own list of cycle roots first; prefetchers are made and
  closed only on readers' and jobs' threads (`Prefetcher.close` joins its decoders with no
  bound). A file a thread left may still read is never closed: its hold keeps its close
  job waiting, and at the quit it is kept to the end of the process.
- **A drive that goes away, or a file cut short.** parseSEG's map guard on Linux and
  macOS, and its unmapped cache on all platforms, turn a read the file or its drive
  cannot answer into failed rows (`dcTruncated`, `dcIo`) or `SegTruncatedError`.
  On Windows, losing a mapped file's drive can end the program on the next read.
  The reader asks `cutShort` before a read (one `fstat`), draws the failed
  rows blank and says so once in Messages; a failed read of the seam, or a drive that
  fails a mapped file for good (`readFailed`), leaves the plot with its picture and a
  Retry, which opens a mapped file again (`UnreadCause` tells a drive from a cut). The
  other readers (the Headers window, FFT and analysis, compare and reference jobs,
  Output, a receiver gather and first breaks) ask `cutShort` and say it in a sentence
  (`core/cutfile`). Output reads its samples with a log of its own: after that ask, a
  row a drive failed on a file read unmapped (`dcIo`) stops the write in the drive words
  (`driveWords`), and a row that failed for another reason stops it with that reason.
  Output removes the part file it had written. A receiver gather and
  first breaks name the file and show or pick nothing from the zero tail.
- **Slow drives.** Each tile says how long its reader waited for the samples
  (`Tile.readTime`, on `fs.now`); a panel whose reads wait 30 ms or more for 64 traces
  (`SlowPer64` in `core/viewport.nim`, read by `slowDrive` in `core/reads/panels.nim`,
  smoothed) reads `SlowReadAhead` (3) views ahead, keeps `SlowKeepAhead`
  (2), in reads of `SlowChunkTraces` (256, also in `core/viewport.nim`) traces, its read-ahead within
  `SlowMaxAheadValues` (128 MiB; the panel's tiles stay within 192 MiB). A request the
  view has left is given up between chunks (a newer note). With **Prepare the next file**
  (`Settings.files.prepareNext`, on by default) the Files window names the file a step
  down would show (`ckPrepare`); once the main panel shows its file with a tile, a
  background job opens it through the index cache (local: `<cache>/index`, never beside
  the file) and reads its first view's samples (`prepareWork`), and the session is kept
  unshown until the user steps to it (`showPath` takes it as an open). A file over 2 GiB is
  not prepared. Measured with the seam (`tslowdrive`, round trips counted): panning half
  a view a step, two round trips a step, 26 of 30 steps waited at the old read-ahead, 2 on
  a drive found slow; stepping through four files at 200 ms a call, 138 calls waited for
  without preparing, 30 with.

**The survey** (`core/survey`, `core/surveyjobs`, `core/spatial`). Where the sources and
receivers are, for the map and for linking traces to the places they were recorded at. One
model, two sources of positions, each a `SurveyLayer`:

- **an open file's traces:** when a file is opened, a job on the interactive lane
  (`positionsWork`, the file in its `reads`, so a close cancels it and waits for it) takes
  the keys in memory (`index.keys`: source and receiver coordinates with the SEG-Y scalar
  applied) a chunk at a time into a layer (`traceLayer`), which goes when the file closes.
  A join's job makes it again with the positions the layer holds and the stations of the
  joined keys (`addLinks`). Only for a file left without a layer whose keys a join or a
  station move has changed are the headers read for the positions (`readOwnKeys`);
- **survey files** loaded on their own, with or without a seismic file: SPS source,
  receiver and relation files and SEG P1 files (`ckLoadSurvey`). Survey files named on
  the command line or by an agent can load directly. File → Open and window drops open
  Import survey. An SPS file is read in 4 MiB chunks (`parseSps`, the
  revision and layout of the first chunk kept), each cut after its last line end and
  parsed by one of up to eight workers while the chunks before it are taken in, in
  order (`eachSpsPart`; "Survey scale" below), so any size is read in bounded memory,
  with progress and a cancel between chunks; lines
  that hold binary bytes are passed by, and a file that turns into other data (16 MiB in
  a row of binary lines or of lines that are no record) is read no further. A P1 file is
  read whole, up to 64 MiB. Text line names (SPS 1.0, P1) become numbers as the import's
  join makes them (`resolveLine` with its line names and trailing digits, the import's
  options in the settings), so the layer has the stations the join finds. A file's
  problems go to the log by line, the first 20 one by
  one, then a count. A file that is not a survey file, or not a regular file (a named
  pipe is never opened), is refused with a message.

A `SurveyFileSpec` in `core/app/surveyrequest` describes how one survey file is read:
its path, format, contents, parsing options and chosen source coordinate system.
`SpsChoices` groups the SPS revision, point and relation columns, header count and record
kind rule. The parser detects the text layout separately. Each
door builds it once and passes it to the job that reads the file: a map load (File >
Open, a drop, Browse or an agent's load), an import (its files as a
`SurveyRequest`, in selection order), Update of changed originals and the spreads' reread.
The spreads request gets each file's choices from its map layer.
A join can supply choices for each file. Project import keeps the choices and provenance
with its held records. An import can use those choices for the same original. A job names
the file format and its read description, which sets whether to keep raw text and numeric
station names. Project import retains the names needed to reconstruct the held records.
Map loads, joins and project imports apply header rows to the first chunk alone.
`core/surveyread.readSurvey` decodes the text of an SPS chunk or a
whole SEG P1 file and returns the records with parseSEG's diagnostics; the H records a
header probe picks out of a file's head are decoded by `readHeaderRecords`.

**Positions are per trace**, so land, marine and transition data all work: each trace's
source and receiver become points of its file's layer, merged only where they repeat, at
the same station and the same coordinates (a land receiver recorded in every shot); a
streamer's receivers move with every shot and stay apart. A survey file's station given
twice is one point, where it was given last (as parseSEG's join takes it). The SPS reader
skips and counts points missing a line, point identifier or coordinate before placement.
For retained records, a missing position or (0, 0) is counted per role (`Positions`),
reported in the log and left off the map. Each role's
points (`PointSet`) are kept in the order of a **uniform-grid spatial index**
(`SpatialIndex`: square cells over the points' bounds, about one point a cell, the points
of a cell side by side; a few points far from the rest, a wrong coordinate, lie in the
edge cells, which reach out without end, so they do not make the cells huge: `grid`):
`nearest(x, y, radius)` looks at rings of cells around the place until no nearer point
can be in the next ring, `within(box)` at the cells the box covers, and `bounds` gives
what fit needs. The levels of detail keep each far point as a point of every level. A traces layer also keeps each trace's point
and station and the traces of each point and station; a survey file's layer finds a
point by station as parseSEG's join finds one (the same index, then any index, then the
first position). **Links:** `tracePoints` gives the points a trace was recorded at in
every layer (its own file's by trace; the survey files' by its stations, filled from the
loaded relations with `joinStations` when its keys lack them), and `tracesAt` the traces
of the open files at a point. **The join** is parseSEG's: the import reads the survey
files again into one `SurveyGeometry` with `addSps` and `addP1` (`core/surveyjobs`), which
merge them with the library's own warnings (a station given twice, units that differ), and
matches with `applySurvey`. Layers are made off
the UI thread and never change once made: a file loaded again, or keys changed by a
join, make a new layer in place of the old (each layer's `keysRevision` says which keys
it was made from). A million traces become a layer in about 0.1 s (land) to 0.25 s
(marine, every receiver a point of its own) in an optimised build; a lookup takes a few
microseconds.

**The Output window** (`ui/imgui/outputwindow`). What its parts share lives in
`ui/imgui/outputparts`: `OutputOutput` (what drawing the window asks the caller to do), the
text-buffer helpers `bufText` and `setBuf`, `cancelJob`, `tip` and `wrappedIn`. The window
re-exports `OutputOutput`, so importers name what they named before.
The SEG-Y binary header set editor (the row that picks a set, the editor window and the job that
reads the shown file's values) lives in `ui/imgui/outbinary`; its `BinaryEditorUi` keeps every
field private and `OutputUi` holds one as its `bin` field.

The part file a write claims, and drops on a stop or a failure, is `core/partfile`:
`claimPart` creates an empty `<dest>.part-<random>` exclusively beside the destination,
and `dropOurs` removes that part and the writer's temporary file. The destination name
is never created or removed there.

`core/tapejobs` lists the sections of a read-only image and reads selected sections into a
new folder. It uses parseSEG for blocks, marks and section contents. The worker checks for a
stop before every block and uses `fs.moveNoReplace` to publish closed part files.
`core/tapenames` derives their names from the first shot number or the section number.
No window reaches it yet.

processSEG's `survey/measuregrid` provides the local transverse Mercator for geographic survey
positions. It precomputes sixth-order Krüger coefficients from a geographic origin and an
ellipsoid, then converts between longitude and latitude in degrees and an easting and northing
in metres. Single and array placement use the same calculation, and meridian convergence uses the same grid.
The projection runs in plain Nim. Its tests use PROJ to check agreement within
0.1 mm over a lattice extending 300 km along each axis from the surveyed origins.

**Stamping a SEG-Y text header.**

`core/stampjobs` reserves one closed file for an exclusive background write. It opens
the file for update before reading any values and holds that handle through the sync.
Templates can use values from the file's own binary and trace headers. The job refuses
`{stem}`, `{file}`, `{source}`, `{date}`, `{clock}`, `{edits}`, `{reference}` and `{version}`
by name. Only per-file tokens require an index with trace keys. For literal text,
parseSEG reads the file headers from a prefix of at most 3,728 bytes.

The job checks the rendered cards in the file's encoding. Before saving the undo
record and again before writing, it checks that the path still names the open file
with the same size, modification time and 3,200 header bytes. It writes the entire
text header. Only cards 1–38 change. The tape label, raw bytes of cards 39–40
(including NULs), binary header and traces stay intact.

`core/stampundo` creates one new NIF file exclusively and syncs it before the header
write. No job changes the record afterwards. The `stamp` node holds version 3, the path,
file size, tape label length in bytes, the file's mark, encoding, and the original and
updated headers in hex. The final `checksum` node stores XXH64 in hex over all preceding
bytes, including the directives and the newline after the stamp. Undo rejects a checksum
mismatch, an empty stored path, a file size too small for the label and header, or
any difference between the two images of cards 39 and 40. It reports “Invalid undo
record” with the record path before opening the target. Read errors name the record
and give the cause.

The mark (`fileMark`) is one hash of the first and last 64 KiB without the 3,200 header
bytes, or of the whole file without them when it holds 128 KiB or less, so a stamp
does not change it. A stamp that fails before it writes to the target leaves the target
alone and removes the record it made. The record stays only when the disk refuses the
removal or the program stops, and it can be incomplete then. A write, sync or close
error after writing starts keeps the record and names it.

Undo opens the recorded path or another place the caller gives for a moved or copied
file. It checks the size and mark and reads and writes through one handle. The 3,200
header bytes say where the stamp stands:

- The original header: undo reports “nothing to do” and writes nothing.
- The updated header: undo writes and syncs the whole original header.
- Each byte the original's or the updated's at its position: an interrupted stamp or
  undo, or a newer stamp that shares cards with this one. The bytes cannot tell these
  apart, so the job fails with `MixedHeader` and the record path in its error. It writes
  the original only when the caller passes `mixed = true` after the user confirmed it.
- Anything else: undo refuses, because a newer stamp or another program changed the header.

An interrupted undo needs no repair of its record. Undoing stamps newest first returns
each header in turn.

A size, mark or header mismatch names both the file and the record. The mark cannot
detect changes between the two ends of a longer file. Undo cannot tell apart files whose size,
marked bytes and header all match. Other programs should leave the file alone during
either job.

**The map** (`core/mapview`, `core/maplod`, `core/mapthin`, `core/mapstate`, `view/maplayers`,
`gpu/mappoints`, `ui/imgui/mapwindow`; docs/plot-window.md, "The map window"). The map's
commands, dialog requests, and shared widgets live in `ui/imgui/mapoutput`. The fold layer
controls, job followers, and drawing caches live in `ui/imgui/mapfoldui`. The wrapping strip
and its Layers and settings popovers live in `ui/imgui/mapstrip`, which keeps the measured
width of each strip group, the filter labels, and the tolerance input. The strip reports a
ruler button click to `mapwindow`, which owns the ruler. The `ui/imgui/mapfollow` module
keeps the highlight, marks, and planned spreads in step with the core. `mapwindow` owns the
renderer and passes it to the followers that upload points. The right-click target and
popup geometry live in `ui/imgui/mapmenu`, which draws the point menu and the hover
information box. A `MapView` is the survey point
at the plot's centre and the survey units per pixel, the
same across and down, so the map is at equal aspect by construction; `core/mapview` moves
it (zoom about a point, pan, drag, box zoom, fit, a new plot size) and keeps it within the
survey: never zoomed out past the whole survey, never past its bounds by more than equal
aspect needs (`keptMap`). The frontend moves the view itself and reports it (`ckMapView`,
with `mapRemember` at a gesture's start, for `ckMapBack`); `AppState.map` (`MapState`)
holds it, the views before it and the layers hidden (`ckMapLayer`, by file and role, so a
file loaded again stays hidden; the groups of layers, Preplot and Recorded, `core/mapkinds`,
are hidden as a whole through the settings, `map.hiddenGroups`, and `drawn` says whether a
layer is drawn, found under the pointer and highlighted), and follows the survey after every command and every
drained inbox (`followed`): a map that showed the whole survey fits the new one, another
view is kept within the new bounds and the frontend follows `jumps`. **Levels of detail**
are made with each layer, on the worker that reads it (`SurveyLayer.levels`, `withLevels`:
`buildLevels` per role): grids twice, four times ... the spatial index's cells, a point per
cell (the first of the cell, a real position), each kept row by row so the points of a view
are a run per row (`runs`), the positions as `float32` relative to the layer's corner; and
how far apart its points typically are (`spacing`), from which the frontend sizes the
markers. `gpu/mappoints` uploads a layer's points and levels once, and each frame draws, per
layer, the coarsest level whose cells are no wider than two pixels (every point,
from the index's own runs, closer in), as point sprites made discs or rings in the fragment
shader, into an image the size of the plot, then the highlight; an image whose inputs did
not change is not drawn again. So no pan or zoom waits for anything: 1 000 000 points draw
about 60 000 at fit. The view models (`view/maplayers`) say what each layer is and its
colour, the highlight (the points of the record on show, `activePoints`: `recordPoints`, its
traces' own points and stations, or the stations its relation runs plan when its headers name
none; of the selection: `tracePointsOf` from a traces layer's stations, so it needs no keys;
and of the plot's hovered trace, `Selection.hoverAt`), what a click on a point does
(`opensRecord`: a source's click shows its record), the points near a place
(`pointsAt`: the nearest within a radius and the others on its spot) and in a box
(`pointsIn`), what the map says of a point (`pointInfo`: station, coordinates and units,
file, the open files' traces at it and their records, a source's field records from the
relation files, `recordsAt`), and the words of coordinates and lengths. The map and its
state report both get these units from `core/mapunits`. **Selecting points** (`ckSelectPoints`) keeps them in `Selection.points` beside the traces and selects
the traces recorded there (`Survey.tracesAt`), or, as a range, the stations along a line
from the point clicked last (`lineRange`, `Selection.pointAnchor`). It skips points with
missing layers or out-of-range indexes. When all requested points are skipped, the selection
stays as it was. The agent reply gives the reason for an ignored command or counts the
points skipped in a partial selection. Map interactions skip these points silently.
A trace selection made anew takes the points away, and `ckClearSelection` takes both.

**Job fold reduction** (`core/records/jobcountfold`). The reducer takes the source and receiver
positions selected by the survey join, together with the call match, shot validity, component
identity and effective kill. It uses the active grid's lookup at the survey midpoint. Within
a recording, each timed shot, receiver line and point, and component supplies one increment from
an in-grid copy; when its copies land in different bins, the copy whose receiver record is listed
first in the survey files decides, whatever order the copies arrive in. When no copy lands in the grid, the identity contributes one diagnostic
for an outside midpoint or for missing positions when every copy lacks a survey endpoint.
The worker keeps up to 16,384 identities in memory before moving them into a private scratch
SQLite database with a 1 MiB page-cache target, in a file of the folder the caller names (the
program's index cache folder, else the temp folder; never a data folder, and never one SQLite picks
from `TMPDIR`). It releases that workspace, and removes the file, when the reducer goes out of
scope. The per-file result contains sparse 64-bit bin counts and diagnostics.

**The shot log** (`core/shotlog`) is one import path over modules in `core/shotlog/`.
`shotmodel` holds the plain values (the column map, roles, a typed `Shot`, problems) and the
text of a typed field. `cellnumbers` reads a cell's number with guards (whole numbers, floats,
seconds as exact microseconds, the missing-value words) and converts GPS to UTC microseconds.
`fieldscan` bounds the fields of a line (quotes, delimiters) and decodes a field's slice.
`headers` recognizes a header name's role (aliases, GPS, UTC, feet, split time), makes unique column
names and fits a header's fields to the data columns.
`timeguess` infers a time column's form from sampled cells (the date-time pattern they share, and
whether plain numbers read as GPS or Unix seconds or microseconds).
`mapguess` samples a text's raw rows and proposes the delimiter, header, roles, units and decimal
convention (`guessMap`).
`core/shotlog`, the old import path, passes on the names it always had, not every
public name of the new modules (the helpers `cellnumbers` exports only for `core/shotlog`
itself, such as `parseNum` and `parseWhole`, are not passed on), so importers name what they
always did, and
keeps `ShotLog` itself, its edits, round trip, map application and typed rows.

**A shot log's shots** (`core/shotmap`) are a survey layer of their own (`loShotLog`, sources only,
one point a row with a position, each row found again from its point: `shotRows`). The layer is
made on the shot log's job (`shotlogjobs.fill`, with the log's index for follow), put in the
survey in place of the one before when the job ends (`setShotLayer`), named by the project's copy from the moment the project holds one, else by the file it was read from, and taken off with the log.
Its tick is a map layer key of kind `mlShotLog`; it is in no group the user can hide, links to no
trace, and the map draws it through the same buffers and levels as the others (a filled diamond:
`skDiamond`).

**The template box** (`core/spread`): the spread planned for the record on show
(`shownSpread`) and for the shot under the map's pointer (`spreadAt`), from the first
loaded survey file with relation records of the domain shown (X for shots, O for receiver
gathers: `shownDomain`); the record on show's relation record is the one the filters' job
found (`RecordQc.record`: processSEG's `recordCompleteness` for a shot, the station at the
record's place given to it when the headers name none, so the box and the filters name one
record; the job runs while the box is on, from the keys alone when no filter needs the
samples), the hovered shot's its station's first (`plannedSpread`); the box round the
planned stations' places along their lines (`boxOf`).
When no relation file has them, a job on the background lane (`spreadWork`) reads the
survey files again (`surveyjobs.readGeometry`, quietly) and makes them: X records
generated from the user's template (`generateRelations`) and O records from them;
`AppState.spreads` keeps them, the job is cancelled and another submitted when the survey
files or the template change (`followMapWork`, after every command and drained inbox), and
the records made before stay drawn until the new ones come. With X records but no O
records, a receiver gather's O records are not that job's: they are the one derivation of
the X file's (`receiverRelationsBySource`: an X number two sources share read as one record
of each; on a job once: `AppState.derived`, `derivedReceivers`)
that the Records window's check reads too, so the Records window, the record shown and the
box count the same shots; it is dropped when the X file goes or an O file is loaded.

**Linking the plot and the map** goes through the selection only. `ckHover` (the plot's
pointer) finds where the trace was recorded, `Selection.hoverAt`: from a copy of its keys
in the panel's tile (`tracePoints`, so a loaded relation file fills the stations the
headers lack with `joinStations`), else from its file's traces layer. `ckHoverPoints` (the
map's pointer) keeps the points and the traces of the open files recorded there,
`Selection.hoverTraces` (`hoveredRevision` goes up when they change), which the plot draws
as its hovered trace through a bit of each tile's marks. `ckShowPoints` shows, in the main
panel, the record of a point's traces (the file shown first, nothing when one is on show).
After every command and drained inbox, `relink` finds both again when the survey changed
and words `hoverNote`, why the hover lights nothing up in the other view (no position, no
station in a loaded file, no trace, traces only in other records), which the status bar
shows. None of it reads a trace or makes a layer again. Without the join, a survey file's
point finds the traces whose headers name its station; one whose headers name none is
linked one way only, from the trace (through the relation file), until the file is
joined with its survey (below). Code outside `core/survey` indexes the survey's layers
(`template l: untyped = st.survey.layers[i]`): a `for l in st.survey.layers` over the
accessor makes ARC copy the whole seq first, every layer (a hundred megabytes for a
million points), each time.

**The survey import** (`ckJoin`, Project > Survey > Import survey, `ui/imgui/joindialog`).
`core/projectjobs/surveyimport` reads the selected originals on a worker.
SPS points and named SEG P1 shots supply the held station rows in their original
coordinate systems. Whole relation replacements and SEG P1 shotpoint details are
staged in packed parts. The records thread commits the held survey and derived template
results together. It then supplies
the survey to `readHeldSurvey`, the reader also used at project reopen. The worker
posts the completed layers and matching geometry together. `takeRestored` publishes
that result and logs the import totals. A seismic file can then be matched to the held
geometry by `planWork`.

Map loads still produce their own layer without a database write. Session-only joins
use the direct load and match path. Compatible relation layers can be reused there
(`joinReadWork` and `Joining.reused`), and the join works on trace keys in memory.
Survey files (SPS S, R and X with parseSEG's `addSps`, SEG P1 with `addP1`) are joined
to an open file's trace keys in memory. The join and units commands refuse CSV requests
before submitting any work.
A file opened again has its original keys. The plot stops reading the file only while its
in-memory keys change, so the join runs in two jobs:

**Clear survey** (`ckClearSurvey`, `clearSurvey` in `core/state`; the confirmation is `ui/imgui/clearsurvey`,
asked from the File menu, the Import survey window and the Project window). The keys of an open
file hold the survey's coordinates in memory, so the file is read again (`dropKeys`: opened anew
and swapped in as Reopen with options does, or closed when no panel shows it); the project's
document and records database lose the survey. Clear is refused while a survey operation is
active.

1. **Read and plan** (`joinReadWork`, interactive lane, the file and the survey files in
   `reads`): the survey files are read into one `SurveyGeometry` with the join's options
   (`mapLine`, `trailingDigits`, `multiComponent`), SPS a chunk at a time as the survey
   loads them (`eachSpsPart`), each file's problems logged. With parseSEG's join of two
   geometries (`SharedRelations`, one component a station) the relation records are kept
   apart. The new layer's records pass with the plan (`mkJoining.relations`, after
   that layer). A rematch can instead name a loaded layer by its file's index
   (`mkJoining.reusedAt`). The map and the join share one copy. Two relation files
   are read once more into one geometry for the join. A latitude
   and longitude file that names no datum is refused; the files after it are only checked
   for the same, and every refused one is posted (`mkWantsCrs`) before the job fails. They
   wait in `core/app/crsstate` for one system chosen from the Files window. The import is
   not run again; the user starts it again. Then the join is worked out on
   copies of the keys (`planJoin`, `readTraceKeys` a chunk at a time, with progress and a
   cancel): per trace, `joinStations` and `applySurvey` on the copy, so the plan is what
   the join will do, trace for trace: how each matched, which stations the survey has,
   how far the headers' coordinates are from the survey's, which traces stay unmatched,
   whether the headers' coordinates are replaced (when the user asks, or when every one
   they give is (0, 0)). Readers go on reading the file meanwhile (shared reads). The
   geometry and the plan come back as `mkJoining`.
2. **Join** (`joinApplyWork`, the file in `exclusive`), only when the plan changes some
   trace's keys: **the stop-the-readers protocol**. The UI thread tells each panel that
   shows the file to let go of it (`pauseReaders`: its reader is shown nothing, ends its
   hold; the panel keeps its tiles, layout and view); the job starts once no job reads
   the file and no reader holds it, checks that no hold is left (`HoldRelease.held`;
   it refuses to join otherwise), and runs `applySurvey(f, g, stats, overwrite)`, which
   bumps `keysRevision`. A cancel that comes before it joins stops it. When it ends,
   done or not, the panels read the file again
   (`resumeReaders`: the same gather at the same scales; the tiles from before are drawn
   until the first new one comes, through `samplesGen`), so new prefetchers and `rowsOf`
   views see the joined keys. A panel shown the file meanwhile waits for the join quietly.
   The step that changes the keys reads no file and runs to its end: the job commits to
   it (`JobContext.commit`), so a cancel then is refused and `Jobs.tend` never abandons
   it (abandoned there, it was said cancelled, "as it was", while it still changed the
   keys). An exclusive job abandoned before that keeps readers out until its work is back
   (`hold` refuses the file of an abandoned exclusive job). The protocol is modelled in `docs/models/joinreaders.nif`
   (a reader near the file while its keys change is never reached; without that refusal,
   it is). The file's Recorded layer changes in the same step: when the join changed which
   stations the traces name, or the file has no layer, the job makes the layer after the
   keys (`traceLayer`) and posts it with the keys' revision (`mkJoined`), and `endJoin`
   takes both in together. No job follows a join for the layer of a file that has one.

A joined file keeps what it was joined with (`AppState.joins`: the files, options, units,
the plan, the geometry and the relation records when they are apart). The map's Recorded
positions are taken once, from the keys in memory as the file was opened, and stay with the
layer. The join's job compares a number made from the stations of the keys before and after
it joins (`stationLinks`): only when the two differ, or the file has no layer, does it make
the layer again, with the positions the layer holds and the new stations. For a file
without a layer (its first layer's job was cancelled or failed) it takes the positions
from the keys before it joins, while nothing has changed them since the open. It reads no
file. A file still without a layer when the join ends, with no job making one, has the
layer's job started by `endJoin` (`readPositions`): that one reads the headers of a file
whose keys have changed. A station move leaves the layer alone.
Its records are checked against the joined relation records (`checkWork` with the join's
`TraceMatch`, every relation file of the join merged, as a loaded layer
cannot), the map and status bar label coordinates with the axis unit of the map's coordinate
system when known (`surveyUnit`: then the units confirmed on import, then a survey file's
SPS H20 and H201, then a seismic file's headers; named
exactly, `m`, `ft`, `ftUS`, and never guessed; `shownLengths` converts the scale bar's and
the ruler's lengths when the map's settings ask for another unit), and
**Select unmatched traces** (`ckSelectUnmatched`) selects the traces the survey lacks a
station for. A tile carries the groups of each row's keys a join gave
(`Tile.joined`, parseSEG's `joinedGroups`), so the display header, the cursor's header box
and the status bar draw joined values in the accent colour. What the join did is said in
plain words (`planWords`), and a join that matches nothing says why (`whyUnmatched`: the
line numbering, text line names, record numbers not in the relation file) and changes
nothing. Units are labels: the dialog starts each at what the headers say and shows the
file's CRS text as read; datum and projection as values are a parseSEG request.

**Survey scale.** A real 3D land survey's files are not small: R files of 200 000
points, S files of 2 000 000, X files of tens of millions of records (2.5 GB for 10 to 20
X records a shot). `tests/utils/bigsurvey` writes such surveys (at scale 1: R 200 000,
S 2 000 000, X 30 million records, SPS 2.1 with a contractor's header records, US survey
feet; a scale `f` takes `f` of the points and of the X records), and a SEG-Y file of four
of its shots (record and channel only: the join goes through the X file);
`tools/surveybench.nim` (`nim surveyBench` for 0.01 and 0.1) measures what follows, each
measurement in a process of its own, and `tools/mapbench.nim` the frames of the running
program. How a read is made fast and small:

- **One read of each file.** The import with a file open reads every survey file once
  (above); the relation file's records are the X layer's, shared with the join
  (`SharedRelations`, parseSEG's join of two geometries). The code before read the X
  file twice and kept two copies of it.
- **Parsed in parallel, taken in in order.** An SPS file's 4 MiB chunks after the first
  are parsed by one fewer workers than there are cores, at most eight (`eachSpsPart`,
  `ParseAtOnce`), each worker its own records' owner (freed by the thread that made
  them: Nim's allocator kept memory freed by another thread, and the program held three
  times what it read), while the chunks before are added to the layer and the geometry,
  in the file's order (what parseSEG's "the later station is kept" and "the earlier
  relation wins" need).
- **No per-record strings.** parseSEG leaves out the text of line and point fields that
  read as numbers (`SpsOptions.keepNames`), reads card numbers without `parseFloat`, and
  keeps a relation run in 56 bytes in one list per domain (`reserveRelations` makes room
  for an X file's records from its size) where it took 154 in a list per record.
- **Nothing large copied on the UI thread or per trace:** the import's end took the
  geometry through an `if` (a copy of the survey on the UI thread); the plan copied the
  station table for each end of each trace; a box selection selected its points twice.
  `tests/tsurveygrowth.nim` bounds this: ten times the records cost at most about twelve
  times the time, a drain stays under 20 ms, and a trace's plan costs against a survey ten
  times larger what it costs against the smaller.

Measured 2026-11-15 on the 32-core development machine (shared: the load average is
given), release builds, before (`7e06d59`, parseSEG 0.12.0) and after (with parseSEG's
branch for these changes); "held" is the process's resident memory after the read, "UI"
the longest the UI thread took to take in a job's results (`drainInbox`), "quiet" the
longest a job went without a word of progress (the Jobs window's bar standing still):

| Survey (R / S / X records, X file) | 20 000 / 200 000 / 3.0 M, 243 MB | 60 000 / 600 000 / 9.0 M, 729 MB | 200 000 / 2 000 000 / 30 M, 2.43 GB |
|---|---|---|---|
| parseSEG `readSps` of the X file, whole (names kept) | 3.6 s, 1.9 GB -> 2.9 s, 1.9 GB | 11.6 s, 5.4 GB -> 10.6 s, 5.4 GB | not run (about 18 GB) |
| parseSEG `addSps(path)` of S, R and X | 6.7 s -> 3.5 s, peak 1.9 GB | 19.3 s -> 11.2 s, peak 5.5 GB | not run |
| viewSEG: S, R, X loaded onto the map (no file open) | 6.3 s, 678 MB -> 1.4 s, 757 MB | 18.9 s, 1.9 GB -> 3.8 s, 1.3 GB | 12.5 s, 3.5 GB (8.4 s at load 10) |
| viewSEG: the import for a file of 8 000 to 12 000 traces | 58.5 s (31.4 s at load 11), UI 568 ms, quiet 44.8 s, 1.7 GB -> 1.5 s (0.9 s), UI 2.7 ms, quiet 107 ms, 754 MB | 125 s, UI 2.1 s, quiet 85 s, 4.8 GB -> 4.2 s, UI 3.1 ms, quiet 161 ms, 1.3 GB | before: not run (about 17 GB; the plan alone about 30 min); after: 14.3 s at load 55, 8.1 s at load 10, UI 7 ms, quiet 0.5 s, 3.5 GB |

Load average 60 to 80 for the first two columns unless said. Cancel, at full scale: in
each phase of the import's read (S, R, X, their layers, the plan) the import ended within
37 to 72 ms of the cancel, 267 ms in the plan's last step, with the map and the file's
keys as they were; the join's step that changes the keys is not cancelled (by design,
above).

The running program at full scale (`tools/mapbench.nim`, Mesa llvmpipe under Xvfb, 1600 x
1000, "Plot and map", load average 18): the import took 8.1 s, and the frames meanwhile
were 10.2 ms (median), 17.7 ms (95th percentile), 42.3 ms (worst, of 774); the map with
its 2.2 million points (about 180 000 drawn at fit, from the levels of detail) idle 6.8
ms; zooming a notch a frame 10.6 / 39.4 / 42.2 ms; panning 10.0 / 31.9 / 34.1 ms;
hovering 9.3 / 27.3 / 30.9 ms. A box selection of half a million points took one frame
of 193 ms, and the frames that drew half a million highlighted points again 100-250 ms
each on llvmpipe; now the selection takes 25 ms in `core` (was 60), and more than 50 000
selected points are highlighted about one a pixel and a half (`ThinAbove`, `core/mapthin`:
those in the view and half a view round it, a cell each, the cells taken kept in a bitmap
of that area; thinned again when the view leaves it or the scale changes by half:
`tguimapload` and `tmapthin` hold it), so the map draws what a screen shows. Thinning
842 000 points takes 4-8 ms in an optimised build (load 50-85), at any zoom; it kept the
cells in an `IntSet` before, 250-620 ms a thinning, and zoomed in close (every point a
cell of its own) freeing the set overflowed the stack and crashed the program (from
about 600 000 selected points on Linux's 8 MB stack, 100 000 on Windows' 1 MB). Run again at load 24 with both: the import 9.5 s, its frames 11.5 / 15.7 / 52.5
ms; the box selection's frames 9.9 / 27.5 / 69.8 ms and the click after it 10.8 / 46.7 /
58.6 ms. At a tenth of the scale, before (load 23): the import 38.2 s with a frame of
393 ms. Before, the import's last step held the UI thread 288 ms at a tenth of this
scale (2.1 s at 0.3x).

**What is left.** parseSEG's `readSps` and `addSps(path)` hold a whole file's records
before anything is done with them (5.4 GB for the 0.3 X file): a reader of large files
streams as `eachSpsPart` does (a streaming `addSps(path)` is a parseSEG request). At full
scale the import holds 3.5 GB: the relation runs 1.7 GB, parseSEG's tables of records and
of their source stations (hash tables, with their room to grow) about 0.8 GB, the S layer
and the station table about 0.6 GB; sorted arrays for those tables, and runs that share
their record's source, would take a gigabyte off. Built with `-d:useMalloc` the program
held 304 MB where Nim's allocator held 830 for the same X file (before
`reserveRelations`): worth measuring for the whole program. The taking in of an X file's
records is now what a read waits for (about 800 instructions a record, in order, on one
thread). The plan's end (`surveyOf`, the record numbers sorted) goes 0.4 s without
progress at full scale. The map's planned spreads (`spreadWork`: a template with no relation
file) read the survey files once more (`readGeometry`); receiver gathers with an X file
only have O records made of every X record once (`receiverRelationsBySource`, from the X
file loaded, not read again): seconds and gigabytes at full scale, not measured here.

**The import's units** (`core/join`, "the import's units"). A survey file chosen in the
window (added, dropped, or loaded with no unit known) has its headers read at once, from
its first `HeadBytes` (64 KiB) only, on a job of its own on the lane of peeks
(`ckSurveyUnits`, `surveyHeadWork`, `mkSurveyHead`, `jlPeeks`; a file on a drive that does
not answer holds no open and no import, only the other peeks for up to `StallAfter`):
`headUnitOf` reads SPS H20 and H201 (parseSEG's `gridUnit` of the header records
alone) and SEG P1's H2000. `CrsState` keeps the result and its size and modification time
by path. A lookup checks the stamp on the peek lane and reads the prefix only when it changed
or the last read failed. The folder watch and the project's original-file check request a
refresh when they observe a different stamp. The selected preview and ticked rows use the same stamp to
notice when their lines need to be read again.
`surveyUnitsSaid` takes the first file's unit, words for each kind of file, and names
the files that disagree. A seismic file's own unit is `headerUnitOf(Session.crs)`:
`summary.coordinateUnits` made exact by the unit of length its CRS names
(`FileCrs.lengthUnit`, from parseSEG's `crs(SeismicFile)` on the open job). `fileUnitOf`
makes the import's unit for the file: the survey's where the headers say nothing or say
"feet" while the survey says US survey feet (SEG-Y's measurement system 2 cannot tell
them apart), with a note; a conflict only for units that cannot both be right. What the
user chooses by hand is the state's (`ckChooseUnit`, `AppState.unitChoices`, an
`ImportUnits`): a survey's by its set of files, a seismic file's by its path, at most 64 of
each; never replaced by a derivation, and taken back by "As the headers say". A unit
nobody chose is sent to the import as the headers' (`JoinUnits.surveyFromHeaders`,
`fileFromHeaders`): the join's own read records what each file says (`JoinSurvey.heads`)
and the plan resolves them (`resolved`), so neither an agent's import nor an Import
clicked while the window still reads records a guess. The units an import was made with
are `Joined.units`, with where each came from. After an import, the file's confirmed unit
stands for its headers' in `unitSources`, and a seismic file's bare "feet" beside a survey
in US survey feet is no disagreement (`unitsDisagree`). The same units are said to
disagree once a session, whichever file brings them.

**The Headers window** (`core/headers`, `core/fielddocs`, `core/headercodes`, `core/inspector`,
`view/headerviews`, `ui/imgui/headerswindow`). What a file is and its file-level headers
are read by the open job with the session (`Session.facts`, `fileFacts`: parseSEG's
`summary`, `channelSets`, `crsText`, `fileHeaders`, `textHeader`, `extendedTextHeaders`, and
the bytes of the blocks without named fields), so the Summary tab and a SEG-Y file's File
headers cost the UI thread nothing. What depends on the record or the traces shown is read
by the Headers reader, a thread of its own (`core/inspector`, built like a panel's reader:
a request replaces the one not yet taken, one being served is given up between traces for
a newer, each file is held while it reads it, a file cut short is not read): a SEG-D
record's headers, and the chosen traces' header fields and samples. The window tells
`core` what it has on screen (`ckInspect`: the record's headers, the traces' fields, their
samples), and after every command and drained inbox `followInspect` works out the traces
the Trace tab is about (`chosenTraces`: the selection; else, with "Follow the pointer", the
trace under the plot's pointer or the traces at the map's; else those pointed at last; the
first `MaxInspected`) and asks the reader again when what is on screen, those traces, their
edits or the plot's processing (as displayed) changed. Each answer newer than the one shown
is taken in (`AppState.inspection`), the newest asked or not, so that a moving pointer
shows each trace a request behind rather than nothing. Every field becomes a `FieldRow`
(block, name, description in plain words from `fielddocs`, value as text and as a number,
the bytes in its block from 1, the file offset); `fieldTable` sets header listings side by
side (traces, a record's channel sets) and marks the fields whose values differ. Header
text is Latin-1 in the files and made UTF-8 for the toolkit. A joined file's trace keys
are not its headers' bytes: the reader gives each trace's keys and the groups a join gave
(parseSEG's `joinedGroups`), and `traceTable` puts a row per key the join gave (its
stations, coordinates, offset, midpoint) above the header's fields, marked per trace, so
the window draws them in the join's accent colour; the reader is asked again when a join
ends (`joinReport.serial`) or a shown file's keys change (a station move). The Summary's
coordinates are the session's (`Session.crs`,
read with the open, as the join window shows them) and, once joined, the units confirmed
for the join (`AppState.joins`). The Summary's lines are made in `core/properties`
(`summaryLines`), so that agent control's `properties` gives the same words; they include
how the file was opened (`OpenFacts`, read on the open job: the standard read as and what
detection says of the first bytes, the index from the cache, a sample or every header,
through memory or by reads, `prefersFloat64`).

**The trace table** (`core/tracetable`, `ui/imgui/headerstable`). The window says what the
table shows (`TableView`: its columns, the record or the whole file, the column sorted by,
Find's column and value, the rows on screen and some on each side, the column graphed)
with `ckInspect`; `followInspect` adds it to the Headers reader's request (`TableAsk`, the
file held as for the other parts). The reader reads only the rows asked for (the keys
from the index in memory, a header field through `traceFieldColumnInto`), and a column the
rows are sorted, narrowed or graphed by for every row of the scope once, in steps of
`ColumnStep` traces between looks for a newer request, kept in the reader's own cache (8
columns, by file, scope, joins, keys revision and name) so that a pointer moving over the
plot (a new request each frame) never starts it again; the order (`orderOf`) is kept too.
The answer carries the rows read, the count, the graph as at most 2048 buckets of least and
most (never
a whole column), and the fields of the scope's first trace for the column chooser. The
window keeps no copy of any of it. Copy, sort, graph and the agent's answer use the numeric values. A cell
of a length, coordinate or angle column shows fewer decimals (`shownNumber`), by the column's
name alone (`digitsOf`), never by a unit, and Find matches that number too.

`core/headercodes` derives the rules for a header from its SEG-Y file or SEG-D record.
Summary, File headers, Trace and the `headers` tool use those rules for code meanings.
Summary uses the first SEG-D record for the file's revision and the selected record for
its channel sets. A SEG-D General Header 2 with revision bytes `00 00` or `00 01`
uses Rev 1.0 rules. The header rows still carry the stored bytes. The status bar and plot
labels name trace keys by the revision carried with the key, including in a gather.

The codes in the type-specific bytes of a SEG-D Rev 3 source description block (phase control,
vibrator, soil and electromagnetic source type), which parseSEG gives no field, are added as
rows of their own by one step, for the record's block and for one in a trace's extension:
`readRecordHeaders`, and `traceHeaderRows` for the Trace tab and the agent's `headers`. They
are not columns of the trace table.

**Header bytes.** The blocks with named fields are read with their fields (`namedBlocks`:
the file's on the open job, a SEG-D record's and a trace's by the Headers reader), so the
hex pane under a header table shows the block of the value clicked, the field's bytes
highlighted, and reads them every way (`view/byteview`, through parseSEG's codecs) without
touching the file. A SEG-Y file's stanzas and User Data attachments (`index.segy.extended`)
are read on the open job too (`StanzaFact`, `UserDataFact`).

**Vendor header maps** (`core/vendormaps`, `core/vendorjobs`, docs/user/vendor-maps.md). The
frontend gives `core` the folders (`setVendorFolders`: the settings folder's, beside the
program's, the environment's; `platform/paths` knows where they are); `core` puts the project's
first. The frontend builds the search paths without checking whether the folders exist.
The vendor job runs on the peeks lane, independently of startup project opening. It prepares
the program's adjacent folder at launch, then checks the folders through the filesystem seam.
A load (`loadVendorFolders`) goes through
parseSEG's `loadVendorMap`, `checkVendorMap` and `addMap` into one `VendorRegistry`, published
for the threads that decode (`currentVendors`); it is made again when a project opens or
closes and by `ckReloadVendors`. The Headers window's reader decodes the file shown
(`vendorBlocks`, from parseSEG's index in memory: `InspectRequest.vendorAt`) and the answer
carries the load it was made with, so a reload asks again. A map of a name already loaded from
an earlier folder is left out; parseSEG chooses among the rest by how much of the file their
`match` says, the first loaded winning a tie.

**Reopen with options** (`core/openchoice`, `ui/imgui/reopendialog`). `ckReopen` names a
file and an `OpenChoice` (the standard, `vfFull`, two's-complement mantissas, the access,
the demultiplexed copy's folder), kept per file for the run (`AppState.openChoices`) and
given to every open job of that file (`openFileWork`, `openWork`: `openOptions`).
`core/app/reopenchoices` retains choices for controls the dialog hides and omits those
choices from the open request. The dialog and its option read judge the rows by the open
job's format facts for the standard the file was read as. For any other standard they show
every option it can have (`hiddenReopenFields`). The file
is opened again with the choice by an open job while the open one stays shown. Only when
that open has traces does it take the open one's place (`adoptOpened`). The Seismic
window returns to its previous record, and the Aux window follows it. A waiting panel
restores the component filter it held for that file. Selection transfer requires the
same disk version and trace format, or a remake from the same raw trace order for
correlated copies. The trace count must match for the selection, analysis windows and
survey join to carry over. Unfrozen analysis windows refresh once the
previous session's exclusive close allows the replacement to be read. A following window
waits for its panel's trace order. When the open fails or has no traces, the file stays as it was and
the choice is not kept. The choice is written to `openChoices` only at that swap. A choice
that changes how the index is made neither reads nor writes the index cache (the cache is
the default reading's), and a file reopened with a choice that is applied is never prepared
in the background with the defaults. One whose kept choices are all hidden is.

**Messages.** The Messages window shows `core/log`; its toggles (auto-scroll, the
severities hidden) are settings. A line whose location names a trace sends `ckShowTrace`
(the file, the trace, and the SEG-D record it counts in, as parseSEG's `Location` has
them): `core` shows the gather holding it, selected, and opens the file first when it is
not open (the request waits in `AppState.jump` for the open). `ckExportLog` hands a copy
of every entry to the disk thread, which writes each as a line of text: making a line
takes a few microseconds (the local time), so a full log made on the UI thread would hold
a frame for a tenth of a second. The session log is written the same way. An import
(settings, a layout) is read and parsed on the disk thread too (`mkRead` carries the NIF
tree), and a reader of these documents words only the first `WordedProblems` problems of
a hostile one.

**The folder's shots** (`core/shots`, `core/shotfiles`). While a survey file with sources
is loaded, the listed seismic files that are steady are read on background jobs, 64 files
a job (`shotsWork`): each through its index cache when that is current (a walk writes none),
for each shot gather's FFID, source station and source coordinates, the file closed on the
job's thread; each file posted as it is done (`mkShots`), and kept beside the index cache
(`<name>-<hash>.shots`), so a file whose size and time are unchanged is not opened again.
The UI thread takes each file in and matches its records to the survey files' sources
(`ShotIndex.matchOne`: by station, by place), all
again only when the survey changes; a job that has not answered for `StallAfter` is
cancelled (`Jobs.tend` abandons it), the file it was on tried again after `RetryAfter` and
not before that job's work is back (`ShotIndex.stuck`: a try that hangs holds a thread), the
rest given to the next job, unless `MaxHanging` jobs given up still hang
(`ShotIndex.givenUp`, `waiting`: the folder does not answer, and a dead share holds two
threads, not one a file); a new listing starts again (its jobs replaced end quietly); files
taken out of the folder are forgotten together, with one match again.
The map rings the matched sources and a click on one shows its file (`ckShowPoints` falls
back to `showListedShot`, with the click's origin).

**The map's filters** (`core/recordqc`, `core/mapkinds`' `MapFilter`, `filterHits`). What
each filter shown marks: those of `TraceFilters` from a background job that reads the
record shown (`recordQcWork`: a chunk of 512 traces at a time, processSEG's
`traceAmplitudeInto`, then `recordAmplitude` over the seismic traces; the headers' dead and
auxiliary traces; the traces parseSEG could not decode; with the relation records of the
domain shown, the loaded file's or those made from the template, kept alive while the job
reads them in place (`SurveyState.qcHeld`), `recordCompleteness` and the same rules for the
traces; a record whose headers name no station checked with the survey file's station at
its place, `shownPlace`), submitted again only when the record, its keys, those relation
records, that station or the filters' need of the samples change;
killed and reversed traces from the edits, traces without a position from the survey, and
the shots whose spread is not their template from the spreads job (`snCompare`), at once.
Each finding is a `FilterHits` (traces, stations, sources, a count, a note), so the
survey-wide QC passes can fill the same filters. The map marks them in the marked-points
buffer, a set per filter, made again only when what they come from changes.

**The index cache.** `initAppState(indexCache = dir)` names the folder for parseSEG's
index caches; the frontend passes `<cache>/index` from `platform/paths`, since `core`
does not import `platform`. One cache per file, named after the file plus a hash of its
full path (`filejobs.indexCacheFile`). The open job reads a cache when one exists
(parseSEG checks it against the file and walks the file instead when it is stale, saying
why in the log). After a walk, both the open job and scans that write a cache save
the index before creating the session. This keeps parseSEG's original delays in the
cache, including NaN, so each open can identify the same unknown starts. The session then
checks for a repeated live receiver and component within a SEG-D record. For files with a
mapped start field and such a repeat, `core/ownstarts` uses the slice reader (`planRecording`)
and the file list's classification (`describeRecording`). Only a continuous receiver gather
with more than one segment of a receiver takes per-trace starts. Traces without a start keep
the record's time. The read follows the open's progress and cancellation. A trace header
that could not be read (a file cut short while open, a drive's failed read) is marked by the
vendor reader and counted by the segment clock (`SegmentClock.unread`), apart from a trace
without the field. With any, the keys are left alone and a problem is added to the file
facts, or a warning to Messages on a leap-second re-read; the slice, its count of shots, the
folder slice, the slice dialog's facts, the file list's kind and a report's side ask the same
count of their own pass and judge nothing from it. The file's own flags are not asked for
this: they stay up after any earlier failed read. A file
whose index cannot be cached (a multiplexed SEG-D file's demultiplexed copy, a file that
changed while it was opened) opens all the same. The folder is kept under a budget
(4 GiB by default): after a save, the caches used longest ago are deleted; reading a
cache marks it used.

**Multiplexed SEG-D files can open concurrently.** parseSEG creates a distinct temporary
demultiplexed copy for each open and deletes it when the file closes.
`core/seismicopen` is the only module that calls parseSEG's `openSeismic`
(`tests/tdemuxopen` checks). It runs on a worker and refuses database files before passing
the path to parseSEG.

**ORC across threads.** ORC keeps a per-thread list of objects that may be in a cycle, and
marks each listed object with its place in that list. An object listed by one thread and
released by another corrupts the second thread's list. So a worker empties its list
(`clearCycleRoots`) after making what it hands over and before posting it, the runners do
it after every job, a panel reader does it after closing a prefetcher (before it ends its
hold on the file) and before it ends, and files are closed on the UI thread, never on a
worker. Tiles hold no `ref`, so they may be freed on either side.

**Guards.** `assertUiThread` and `assertWorkerThread` (`core/threads`) begin every proc
that belongs to one side; they are checked in debug builds (`-d:threadGuards` keeps them
in release). The frame watchdog (`core/watchdog`) times each frame's work in debug builds
(`-d:frameWatchdog` in release), leaving out waits such as the buffer swap, and logs every
frame over budget (50 ms) with its parts, longest first.

### The program's own files

The disk thread (`core/diskio`) writes the session log, messages and settings.
The UI thread hands text over, with one exception: a new failed Dear ImGui check is
appended to the session log and flushed by the UI thread at once (`ui/imgui/asserts`).

- **Windows crash file.** Before the window opens, `core/crashlogs` gives
  `platform/crashfile` the session log path with a `.crash` extension. When the GUI
  starts without standard error, the platform opens a separate handle. Nim's
  `errorMessageWriter` sends unhandled exceptions, Defects and handled signals to
  it. `outOfMemHook` writes a fixed message because allocation failures bypass
  that writer. `platform/faultline` puts a top-level filter and signal handlers in
  front of the runtime's: the first fault on any thread writes one line (the
  exception in words, the address, the image base, the thread) from a fixed buffer
  to the same handle, or to an inherited standard error, then ends the process
  itself. A second fault waits for that dump, then a grace for the thread that
  wrote the line to end the process first, and ends it if that thread did not.
  Nothing is handed on, so Nim's stack trace and Windows' crash report are not produced.
  On normal return the platform restores both hooks, removes the filter and
  closes the handle (left open when a fault is being written), then the core
  removes the file. Startup keeps five crash files, counting
  those renamed `.seen.crash` and dumps whose crash file is gone, and drops older
  empty files; a crash file's `.dmp` goes with it, and the warning names it when
  it holds data and the crash file does not say it is missing, else quotes that
  line and removes what is left of that dump; an empty dump is removed and not
  counted. The newest file is the
  one written last, not the latest name and not a session log. A nonempty file that
  has not been renamed is reported in Messages. That warning counts as told only
  when that row is visible inside the Messages list; that run's normal return
  renames the file
  `.seen.crash`. A start that returns before the draw leaves it. An empty file newer
  than every other crash file is announced as well
  ("The last run ended without a message") and then removed. See [Windows](windows.md#crash-files).
  Wherever the line goes, `platform/crashdump` readies a minidump `.dmp` beside
  the crash file at start (dbghelp loaded, a thread waiting); the thread whose
  fault wrote the line wakes it and waits for the dump, a bounded time, then
  ends the process. A second fault waits for that dump, then a grace for that
  thread to end the process first, and ends it if that thread did not. A dump
  not written is said on the next line. That
  thread removes nothing: the file of such a dump stays until the next start,
  which removes an empty dump, and the dump of the crash file it reports when
  that file says the dump is missing. The redirect tells the core
  whether Nim's diagnostics moved to the file (`diagnostics`); its cleanup also
  ends the dump's thread, and when a fault already has the line it ends the
  process instead (`crashdump.endAfterFault`: the dump waited for, a grace,
  exit code 1).
  See [Windows](windows.md#crash-dumps).

- **Session log.** One file per run in the log folder (`platform/paths.logDir`), named
  `viewSEG-<start time>-<process id>.log` (`core/persist`); the newest 20 are kept. Every
  entry of the message log becomes one line (time, severity, source, text, then the file,
  the place in it and the byte offset), the entries logged before the file was opened
  first: `AppState.persist`, once per frame, hands over what was logged since
  (`MessageLog.since`), and `shutdown` the rest. The disk thread flushes each append.
  On a deliberate quit, the frontend hands over the quit line before leaving the
  frame loop. The append queues behind the tasks already waiting on the disk thread;
  the UI pumps events for up to 200 ms for those writes and this batch, enough for an
  ordinary local append without holding up the shutdown saves on a stalled drive. A
  timeout leaves the batch queued, or running if it is already under way, and nothing
  is cancelled. The writer counts append batches in order, including a merged batch
  only once. The wait ends when that batch has flushed or failed, even if other work
  remains. Without a session log it is skipped.
  The in-memory limit of 10,000 entries does not cap the file size.
  The frontend echoes the log to stdout
  only when it is a terminal. Tests do not write one unless they ask
  (`RunOptions.persist`).
- **Messages file.** One new file per start in the Logs folder of the project open first,
  `messages-<start time, UTC>.txt` (`core/app/messagefile`, armed by
  `AppState.logToProject`), the same lines as the session log, the entries logged before
  the project was open first. `persist` hands over what was logged since at most every
  `HandEvery` (at most once a second), `shutdown` the rest. The first append takes a name
  no file has (`fresh`: `-2` after a start in the same second), so an earlier start's file is
  never appended to. A file that cannot be written is said once and not tried again that run.
- **Settings.** One typed `Settings` object (`core/settings`), a default for every field:
  the theme, the main window's place and size, the recent files and folders, what a new
  plot window starts with (display mode, fills, overlap, colours, density's colour map,
  gain type, amount and settings, clip percentile, order, display header: whatever the
  user chose last; polarity is not kept), Units (metric or imperial, for what a plot
  shows of a mass, force or velocity; stored values stay SI), scale units, per-monitor calibrations, the
  status bar's fields, the sort presets, the user's own sort keys and the cursor time line. Changed
  only by commands:
  `ckSettings`, and the plot window's `ckDisplay`, `ckSort` and `ckHeader`, which the plot
  defaults follow, `ckExportSettings`,
  `ckImportSettings` (read on the disk thread, taken in as an `mkRead` message) and
  `ckResetSettings`. Kept as NIF in `<config>/settings.nif` (`core/settingsnif`, through
  the small reader and writer `core/nif`), read at start before the window opens
  (`persist.loadSettings`), and saved atomically by the disk thread a second after the
  last change (`SaveDelay`) and at shutdown (`AppState.keepSettingsIn`, `persist`). A file
  that cannot be read is moved aside as `settings.nif.<time>.bak` and the defaults are
  used (one that cannot be moved aside either is left as it is, and that run saves no
  settings); one with settings that cannot be used gives the others, and a copy is kept;
  the log says which, with the line, the first 20 problems one by one and a count of the
  rest. A reset keeps a backup of its own (no two resets share a name, even before the
  first is written). The reader skips legacy `displayPresets`, `plot.processing`,
  `plot.breakModel`, `aux.breakModel`, `referenceId` and `vibRoles` entries without
  reporting a problem or scheduling a rewrite. Only the project document saves
  those choices.
  A release that is not portable may carry site defaults in its
  `config/settings.nif`. The exports (`ckExportSettings`, `ckExportLayout`, `ckExportLog`)
  never write over a seismic file the program has open, is opening or closing, or lists.
  In the menus every import and export sits with what it is about: Project (the survey and
  the settings), Tools (the messages' export) and Window (the
  layout), each there only (the Messages window's own Export messages... button aside).
- **Who changed it: what is saved.** Every `Command` carries where it came from
  (`origin`: `coWindow`, the default, or `coAgent`, which only agent control's `command`
  tool sets). A change from either updates what the program shows and uses.
  User changes and admitted `ckMapFilters`, `ckMapOptions`, `ckFollowLatest`, `ckReportOptions`,
  `ckNoiseOptions`, `ckHeadersOptions`, `ckShotLogOptions` and `ckComponentColours` commands
  are saved for the next run.
  `AppState` holds the settings twice: those in effect (`settings`, what the windows
  read) and those kept (`keptSettings`, what is saved and exported). A command's edit of
  the settings goes through `change`, which makes it on those in effect, and on those kept
  when `keeps` says so; it is written as what changes (a file put first among the recent
  ones), so it can be made on each. Opening or leaving a project can install
  a whole value through `takeSettings`. A window's `ckSettings` and `ckDisplay` send whole
  values built on what is in effect, which holds what an agent changed: only what the
  command changed is
  kept (`settings.carried`: a new plot's display field by field, every other setting
  whole), so a new display mode chosen after an agent's gain keeps the user's gain.
  What a command starts carries its origin to its end: an open's (`Pending.by`) to the
  recent file it adds, a listing's to its recent folder and the file it shows first, a
  file's open to its reopen after another program changed it, an import's to the
  settings read. A Fixed gain's amplitude taken from the data is kept only when the kept
  settings wait for one too. The arrangement an agent reports (`ckLayout`) is not saved.
  An agent's trace edits are remembered with the file from level keep up and only shown at
  change: `FileEdits` keeps the lists as shown and as kept, and a step reaches what is kept
  when `stores` says so.
  `tagentsession` lists every setting the settings file holds and the agent command that
  reaches each for the session, if any: a new setting fails it until it is decided on.
- **What is remembered about a file** (`core/identity`, `core/records`, `core/memoryjobs`,
  `core/filememory`; docs/plot-window.md, "Edits to traces"). A file's trace edits (the
  user's kills, reversals, exclusions, "reverse all", own filters, time shifts and auxiliary
  marks) and what the user forces it to be treated as are kept by the file's **content**,
  never in the file and never by its path, in the records database of now (`storeFor`).
  With no project open, that is `<config>/records/records.vsdb` (`rememberFilesIn`, which the
  frontend calls with the settings' folder: tests that do not call it remember nothing). A
  writable project with an id uses its own,
  `<config>/records/projects/<id>-<folder hash>/records.vsdb`, created empty when it is not
  there. At open, the project lock protects reading `project.nif` and saving a new id if its
  field is absent (`core/projectjobs`). The working database stays outside the project folder.
  A project's records start empty. Records made with the project open in an earlier version
  are in the program's own database and are shown only with no project open.
  Edits made with no project are not brought into a new
  project. A records database written by an older version, the user's or a project's, is
  renamed aside beside itself and a new empty one starts; it is not converted in place. So
  is one whose version is current but that lacks a table, column, index or trigger of it
  (`schemaGaps`, judged after the open), except a missing `pick_mark`, which a writable
  open adds in place (`AddPickMark`) and a read-only open or a copy's check overlooks
  (`withoutPickMark`). A file of ours at version 0 with no schema yet
  (schema cookie 0: another open is making it, or one stopped before its first schema step
  was committed) is new, not older: `schemaVersion` says so and `open` makes its schema.
  In `open`, one SELECT reads the application id, schema version, total number of schema
  objects and number of tables. A concurrent creation cannot leave the reader seeing
  version 0 alongside the new tables. A writer that sees an empty schema checks the
  version again after acquiring the write lock.
  A project that cannot be written is refused before it opens.
  A file this process already holds is not judged again. A header that cannot be read is
  not called older.
  A content is a row (`content`: its size, the XXH64
  hash of its first and last 64 KiB, `quickIdentity`, and of every byte, `fullHash`, once
  taken), with where it was seen (`sighting`: the path, the name and the modification time to
  the nanosecond), its edits (`edits`: the lists as NIF, `editPartsText`, the counts, and a
  revision) and its treat parts (`treat`, a column and a time each).
  The project store keeps first-break judgements and overrides in `pick_mark`
  (`core/records/pickstore`), keyed by content, zero-based trace ordinal in the file
  and source (user or agent). A NULL pick time means a verdict alone. The row keeps
  the verdict (none, good, bad or cannot judge), reason, signal-to-noise ratio,
  pick minus model, first-motion sign, picker input hash and time of judgement.
  The automatic pick and model time are evidence for that mark only. Automatic picks
  are recomputed. Times on a trace are in ms before any edit shift.
  `rqPicksWrite` replaces the supplied keys together and `rqPicksRead` reads one
  content. The write advances `last_seen` to the newest mark time if later, so
  compaction rechecks the file's age against any marks made since the preview.
  The store thread records its own change number only if no other writer intervened.
  A reason is stored cut to 256 bytes, as a station move's note is. A store
  that could not be opened and a read-only one refuse a pick write with the same
  answer; nothing is kept in memory instead. A stored row that is not a valid mark is
  left out of a read and logged, including a source or verdict with a noncanonical
  spelling. The content's other marks are still read.
  An agent keeps a mark with the `pick verdict` command (`core/app/pickstate`, at keep):
  one trace of the record a panel shows. For a receiver or CMP gather, `core/flows/records`
  resolves the source file trace and content from the matching open file or the gather's
  edits and source lookup. If an open file has no content yet, the verdict waits
  by path for `makeContent` and is handed on only when that request can bind the file
  to the made content. A failed make, a change of content, Forget or a project switch
  drops the waiting verdict and says why in Messages. Rechecking a file on reopen
  suspends new verdicts even when the size and modification time still match.
  Outstanding writes are matched to the previous mark by content and file trace
  across panels. The picks table keeps its last completed marks snapshot while the
  same content refreshes. Replacement answers need a current read of that content.
  With a receiver or CMP gather on display, the frame loop reuses the contents in the
  marks read table while the database, visible gather sessions and shot contents,
  and the source binding, gather edit content and remembered-file revisions match.
  The frame compares the remembered-file revision without visiting the entries,
  and compares the visible keys in place. A refresh or retry can still send a
  read on that frame. Answers find their content by request id.
  An override must lie within the source trace's sample times. A shot record uses
  its in-memory index. A receiver or CMP gather keeps each trace's original span alongside
  the source file trace number before padding, cutting or shifting the samples.
  `state` supplies the project's own store id only when that database is active.
  Picks left visible while a new guide runs or after it fails cannot be judged.
  `pickstate` refuses with the reason or fills the program's own numbers from
  the panel's live picks (the pick judged, the model's time, the residual against the
  model, a basis hashed from what the picks were made with: what they were picked on,
  the high cut, the picker's window, the second pass and its guide model, the
  component switches and fitted component, the killed traces and the picker's
  version and constants) and sends one `rqPicksWrite`. The answer is taken in
  `core/flows/records` by its request id; a failed write is said in Messages, `wait`
  names a verdict waiting for content or a write answer. A switch of the database
  reports that each unconfirmed write may not have been kept and stops tracking it.
  A step-5 database missing only `pick_mark` gains the table on its first writable
  open, in place (no version change, nothing set aside); a read-only open or a
  folder copy's check uses it without the table. Its pick reads find no marks and
  its content rows and removal plan count zero marks.
  A changed file leaves its marks with the old content. A marked content counts
  as having data for compaction. Removing it deletes its marks. Joining identical
  contents keeps both sets of marks, taking the newer judgement for the same trace
  and source (the surviving content wins a tie).
  The same file
  also holds the job tables (`job_source`, the project's one shot table, one row per shot
  keyed by its time in UTC microseconds; `shot_column`, the columns a shot-log file brought,
   a system one by role and a user defined one by name; `job_source_text`, a shot's cells by
   column, with the sort key of the import that wrote each cell; `job_receiver`, one
   row per receiver station; `job_source_part` and
  `job_receiver_part`, the counts per component group; `job_grid` and `job_bin`, a fold
  grid and its occupied bins; `job_meta`, one row of the job's kind, revisions and grid).
  The first job-count commit writes the map's survey fold grid into `job_grid` and
  `job_meta.grid_id`, with the pre-plot fold's first inline and crossline, and a bin row
  names its inline and crossline numbers, so the map reads the stored fold on its own
  pre-plot grid; a later commit bins only on that stored grid. Clear leaves the grid.
  The tables `preplot_receiver` and `preplot_source` hold SPS points and named SEG P1
  shots keyed by canonical line, canonical point, index and code. Each record keeps the input
  station fields, coordinates and ordinal and links to `survey_file`. At import those
  fields come from the parser. At restore the worker places them in the project system:
  it reads each held file's points a page at a time in the file's order (an index on
  `(file, n)`) and builds its layer as it reads, so a restore holds one page of points, not
  the survey's.
  `filekinds.heldKind` labels the layer and its header from the original name,
  format and record kinds in `survey_file`. A layer read outside a project uses
  the same rule with the records on that layer.
  The schema also provides `survey_header` and `survey_part`. The packed store
  (`core/records/surveyparts`) stages X and O relations and SEG P1 shotpoint details in
  parts of at most 65,536 records. Each part has an XXH64 of its kind, record count and
  payload. A read returns one held part and names the file and part if the hash fails.
  The store thread stages and reads one part per bulk request, yielding to interactive
  requests between parts. An import replaces relation parts by kind and publishes P1
  details with their original files in the same transaction as the point upserts and
  derived counts. Clear survey
  deletes held and incoming files, including their parts and headers, in one transaction.
  Opening a writable project database sweeps any remaining incoming files and their parts
  and headers.
  Opening a project uses the restore worker for the map and keeps the database rows
  as saved. A new database starts with empty project tables.
  One survey operation is active at a time. The import action, Update survey, Clear survey and
  direct loads onto the map share the same admission check (`surveyRefused`), which
  also refuses them while a records-database Import runs. Close, quit and project
  switch wait for active survey work. One database transaction publishes the import
  before the worker builds the map layers.
  Each fill merges its R and S points independently in the same transaction as its
  file rows, receiver results and template counts. For each station named by a file, the
  merge replaces its set of codes and keeps the first record of each code. It stages the
  file's points in a temporary table; one statement writes them over the held records of
  the same keys and one removes the codes the file no longer supplies. Stations the
  file omits stay, including when it has only a header. SEG P1 shots merge with S stations
  by the same rule. Survey writes use the database's exclusive job resource.
  Importing a shot log into a writable project with an id merges it into `job_source` by
  time through two store-thread requests: a plan that writes nothing (new times, the
   stored times the file lacks, duplicates, unreadable times, the table's revision), then the
   merge with the answer Keep or Remove, bound to that input and revision and checked again
   in its transaction; the merge returns the counts and each time's validity change. The merge
   is ordered writing work, so Close, Open, New and a quit ask while it runs, naming the import
   of the log; the plan is not. The import
   is the only writer from a shot log; there is no list of loaded logs beside the table, and
   Clear shot log empties it when that database is open and writable. A table for this run
   only is cleared and the project's stored shot log is not changed. Import survey and
   Update survey write
  `job_receiver` (one row per finite receiver line and point) and sets `template_receivers`
  (receivers of a source in the X records; NULL when there are none) and `template_sources`
  (sources that call a receiver in the O records) from the retained geometry in one
  store-thread request. Survey fill hands its preplot and relation change to this
  request by ownership transfer. Accepting a generated O refreshes counts without replacing
  station rows. O records set the counts of omitted receivers to zero, including when
  the X is unchanged and R is absent. A later fill of the same X without O keeps stored
  counts for surviving receivers. A new survey without O sets those counts to NULL even
  if it omits R. Clear survey uses the same exclusive database job resource. Its transaction
  empties both preplots, the survey file rows and the receiver results.
  Shot-log rows stay and their template totals become NULL. A shot-log import
  committed while a survey is loaded sets `template_receivers` again after its merge. No project writes nothing. The merge
  and clear of those rows is
  `core/records/jobqueries` (one transaction each, on an open database). **Only the store thread
  touches it** (`core/records/storethread`, the threads table): the UI thread hands it
  requests and takes the answers from the inbox (`mkRecords*`, `takeRecords`); a job asks it
  and waits up to `jobAskMs` (`ask` through a `StoreLink`, `RecordsAccess`); the file layer
  refuses every `*.vsdb` name to anything else. A job-table write is one of those requests
  (`rqJob`, interactive, one transaction), naming the project store captured when it was
  made. It is refused, not sent to another database, when that store is no longer open,
  the slot is read-only, or it is the user's own database. A stop commits a request
  already handed; one not yet handed is not sent. The stored counts are read back the same
  way (`rqJobCountRead`, interactive, `core/records/jobcountread`): one bounded page of the
  receiver or shot rows, filtered, sorted (ties by row id) and summed in one read snapshot,
  bound to the tables' revision (`job_meta.count_revision`, `shot_revision`). The next page
  follows a cursor; a cursor of an older revision reads nothing and says stale. Refused for
  the user's own database. The reports' Database tabs ask this way too
  (`core/app/jobcounttabs`: the page on screen and the unfiltered totals, again every few
  seconds while shown); their CSV is read on a worker through its own read-only connection
  (`core/app/jobcountexport`). Both reports protect data files their scans read, files
  open in viewSEG, and the project's own files (`core/exporttaken`:
  the records database, and `core/project`'s `ownFiles`: its copy in the project folder,
  the project document and the survey files the project holds and those they
  were read from, at their path in the project and where they were found, not a same-named
  file only beside the project folder); the list is taken when an export button is clicked and the
  destination is compared with it. Where the store open is the user's own, the tab shows why
  the read is refused. The whole shot table is read back by
  `rqShots` (interactive; `readShotTable`, one transaction, so the rows, the column catalogue
  and the cells are of one revision); `core/app/shottable` makes of it, on a worker, one
  immutable view per revision (`ShotTableView`: the shots ascending by time with their stable
  ids, a follow index and a map layer, `loadShotTableWork`). The app's `shotTable` field
  reads it when the project's database opens and after each merge or clear of the table,
  and forgets it when the records database changes (a project change, Database > Import).
  A cell edit of the table is a job-table write (`joEditShot`, `editShotCell`): the cell and
  the typed field it carries in one transaction, the shot's id, time and results kept; the
  table is then read again. Undo and redo write the same way, by the shot's id and the
  column; a step is kept only once written, a new edit clears redo, the history holds 1,000
  steps and is cleared by a merge or clear of the table and by a change of database. A
  shot's time is its key: its column is refused (D392). The Shot log window draws the
  table with the log grid's own code (sort, column drag, header menu, filter, follow and
  choice), its columns the catalogue's (`catalogueMap`, `catalogueKeys`) and its sort read a
  batch a frame (`advanceTableSort`); its layout is the project document's `shotTable`
  entry, or one an agent below keep set for the run (kept in `ShotTable`, dropped with the
  level). SPS export writes the view in force and keeps its revision. **At open** (`identify`) the file's stamp
  (size, quick hash, modification time) is read by a job on the interactive lane and looked
  up (`identifyWork`: never on the UI thread; a drive
  that does not answer holds the job, the plot opens as always). Where the file stands is
  `RecordState`: being read and looked up; then **confirmed** when one content of its size
  and ends has a sighting at its modification time (`confirmedOf`, no hash: a file renamed or
  moved keeps its time, so it keeps its edits), its edits and treat applied in the same step
  that lets it be edited (`confirm`; `FileEdits.remembered`, no step of the history); **new**
  when no content has its size and ends (`becomeNew`; its content is made at its first kept
  edit or choice, `makeContent`, and its full hash then taken to fill `full`); **checking**
  when such contents exist and none is proven by the stamp: the hash of every byte decides on
  the lane of hashes (confirmed as the one it equals, with a new sighting; else new, said
  "holds other content", the contents with no hash offered). Until a file is decided its edits
  are refused with words (`refusesEdits`, `checkingWords`: the panel's title says "edits being
  checked", the Project window the reason) and nothing remembered is shown, so a remembered
  record never arrives under an edit made meanwhile. **A file that changes** while open, or
  between two opens in one run (its size or time moved), loses the edits made on its earlier
  content before anything is shown or written (`detach`: parked by content, `parked`, and
  given back with their history if the file is confirmed as that content again; said "was
  rewritten"); edits of no content (a run that remembers nothing) are set aside as "Clear all
  edits" does, so Ctrl+Z brings them back. **Writing** (`storeEdits`, once a frame from
  `drainInbox`, and at the quit `storeAtQuit`): one write a content whose kept edits changed,
  with the revision it expects (`Bound`); one in flight at a time per content, the next once
  its answer came. A write another program got in before is `ewConflict`: what both kept is
  kept (`merged(base, ours, theirs)`, `takeTheirs`), shown and written back, and said; a
  content removed meanwhile is made again once by the file's stamp (`ewGone`). Another
  program's write is also seen by the store thread's poll (`mkRecordsChanged`): the contents
  bound here are read again and merged the same way. A database that cannot be opened is
  `ssUnavailable` (said once): edits are then kept for the session only, the stamp still read
  first. With no records database at all (`records.isNone`, a run that keeps none) no stamp is
  read: the file's edits are kept for the session at once. A receiver gather
  compares each such file's quick identity with the one read at open (`showsOpen`) and does not
  show those edits when it differs, saying the file changed on disk. **Offers**: a lookup
  also gives the other contents with edits seen at the file's path (earlier outputs of its
  name) and edit sets set apart there; they are said and listed in the Project window, and
  applied only by the user (`ckImportEdits` with the offer's key: one step) or forgotten
  (`ckForgetFiles`). **One file under two paths** (a copy, a hard or symbolic link, opened in
  one run): `edits` is keyed by `keyOf(path)`, the path itself or, once two paths are known
  to hold the same content (`linkSame`: bound to one content, the same full hash, or the same
  size, ends and time while no content was made), the first path's (`editKey`); `link` merges
  their `FileEdits` (`merge`: the union, both histories); a path that changes on disk leaves
  the group with a copy (`unlink`). **The folder listing** reads what each listed file is
  treated as with its kind, one lookup for a batch of files (`kindsWork`), never a walk of the
  store. **The File memory window** reads contents with edits, choices or pick marks
  (`ContentRow.keepsSomething`) on a job
  (`listMemoryWork`: one page and their sightings, `memoryList`, each named by its key
  `recordKey`), then looks at where each file is, folder by folder (`lookWork`: gone, its
  folder not reached, or "not answering" once a folder's look has been silent `StallAfter`,
  the folders after it looked at by a new job) and removes those the user confirms
  (`ckForgetFiles`, each said in the log). The window and the named `memoryOptions` read
  build their rows with `core/memorydocs`. The read uses AppState. The window also supplies
  its selection, days and open confirmations when drawing. A job reads what the
  database holds (`ckLookDatabase`) on the store thread (`countsRequest`: `counts`, including pick
  marks and how many files have them, the job tables' rows
   together and the file's pages; then `planRequest`: `compactionPlan`, sparing the contents
   open files are, are bound to, are checked against or park edits of (`spareIds` in
   `recordspage`; state passes those ids) and kept in
  `core/app/recordspage`. The removal the user confirms (`ckCompactDatabase`, never an
  agent's, never beside a job that writes, never while a file open now is still being
  identified) is sent as `compactRequest` in the step that confirms it, never by a job
  (D483): the store thread serves its requests in order, so a file opened after the
  confirm is looked up after the removal; its answer comes back as mail
  (`takeCompacted`, by its request id), and a look follows. The request takes ownership
  of the planned and spared content ID lists.
  On the store thread, one write removes what the plan shown still holds (`compact`). The
  file is not rebuilt (D484): it keeps its size and a later write reuses the freed pages.
  A write that fails is `akFailed` and leaves the rows. The plan's age limit is
  `Settings.recordsAgeDays` (D150); when the store answers that the database is ready,
  `autoLook` reads the plan for it (none at 0) on the background lane, so a file opened
  while the store is busy never waits behind it, and one holding an older file is said in
  the log and opens the window (`RecordsPage.offers`), nothing removed. **A file's list** (`ckExportEdits`:
  NIF for a `.nif` name (`memoryDocument`), otherwise CSV with each trace's record and
   channel from its keys, read on a job) and back (`ckImportEdits`, read and taken apart on
   a job, `importEditsWork`, one step). Import compares CSV names and NIF sizes, and compares
   NIF content hashes when available. When those hashes could not be compared, the import says
   only the size was compared. Edit > Export trace edits and Edit > Import trace edits
   send those commands after the user chooses a list. Both commands require the user.
  The menus disable these transfers while a receiver gather is shown.
  The Project window's Apply them to this file sends `ckImportEdits` with an offer's key.
- **The project** (`project.md`; `core/project`, `core/projectnif`,
  `core/projectjobs`, `ui/imgui/projectwindow`). `core/projectjobs/jobpost.nim` holds
  the posting and path helpers the project jobs share (`post`, `writeWhole`, `realPath`,
  `postResult`). `core/projectjobs` calls them and does not pass their names on.
  `core/projectjobs/dbtransfer.nim` holds the records database Backup and Import jobs.
  `core/projectjobs/surveyimport.nim` reads the originals and submits the database
  publication, deriving receiver-domain O records when an X file arrives without O.
  `core/projectjobs/surveyrestore.nim` rebuilds survey layers and join
  geometry from the database and plans joins for files opened in the project. On reopen,
  a P1 placement refusal reaches Messages and Jobs while the usable layers are published.
  When an import commits and the layer rebuild fails, the state keeps displaying the
  previous map and reports the saved survey and the need to reopen in Messages.
  A folder for one job, recognised by
  its `project.nif`. Files lists the contents of project folders in the current project.
  An explicit project open or a user's project drop runs `inspectProjectWork` on the
  interactive lane before requesting a restart. A single drop is classified on a background
  job before it can replace the Files listing. The new copy opens and locks the project.
  A project has a versioned document, a window arrangement and job settings
  (`layout.nif`), and a cache. Its records database holds the survey. Data folders
  stay untouched. `AppState` keeps the project open, tracks its jobs and survey
  geometry, and queues opened files to be matched to that geometry by `planWork`
  (`followProject`, after each command and drained inbox). The document holds the named
  display presets. `core/app/plotchoices` holds a temporary list only while it differs.
  The Seismic gear, option descriptions, Apply and state reports read the list in effect
  through `core/reads/project.livePresets`. A window's `ckDisplayPreset` replays an
  accepted edit by name on the document. Apply and agent edits leave it alone.
  `core/reads/project.liveProcessing` combines the project's filters with the temporary
  filter choices in `core/app/plotchoices`. A plot filter edit saves only the changed
  groups. A fresh Seismic layer takes `core/reads/project.liveBreakModel`, the temporary
  model in `PlotChoices` or the model in the document. A window's `ckDisplay` saves a
  changed model only for Seismic. Replacing the project clears the temporary choices.
  The project document holds the selected reference and vibrator roles per layout.
  `core/app/vibchoices` holds only temporary differences. `chosenReference` and
  `vibRoleChoices` read the choices in effect, including an empty selection or list.
  A window selection replaces the saved reference. A window role or polarity edit
  writes the complete choice for that layout, even if only the temporary list
  contained it. Undo and redo restore both lists. Dropping below
  change discards both temporary choices.
  `saveArrangement` writes the arrangement and the windows' job settings to the
  project's `layout.nif`. An in-process close (`leaveProject`) keeps the arrangement and resets both
  the live and saved window books to their defaults. In the program a project change, with a
  project open, is not made here: the frontend turns `relaunchOnProjectChange` on, the
  command records the project the new start opens (`core/app/lifecycle`, passed on by
  `core/app/relaunch`). An Open job
  checks the destination first and a New job makes it first. The frontend quits as for Quit and
  starts the program again with `--project=<folder>` and, when agent control is on, its
  socket and level, and `--project-by-agent` when an agent asked (the new start opens the
  project as the agent's: for the session only), and `--fullscreen=<x>,<y>` when the main
  window is fullscreen (the screen's top-left corner). A quit asked by the frame that records the
  new start wins: the program ends. A state without the frontend (the core's tests) changes the project in
  place. The document is written by the disk thread
  as the settings are. One program at a
  time writes a project: the first holds `.lock` (`fs.lockFile`) and names itself in
  `owner.nif`; a second does not open it (the log and the status line say why).
  **Earlier outputs** (with a project or without): the lookup of an opened file gives
  the other contents with edits seen at its path and the edit sets set apart there; the
  contents of its size and ends that no hash tells from it come when its hash does
  (`takeHashed`). Each is said once (`sayEarlier`, `sayUnconfirmed`), kept as it is, and
  listed with the file (`earlierOf`, each named by its key), for the Project window's Apply
  (`ckImportEdits` with the key: `applyOffer`, offered when its `traces` match) and Forget.
  While a file is not decided, the plot's title says so (`editsChecking`).
- **Layouts** (`core/layouts`): the toolkit's own layout text (Dear ImGui's `.ini` form,
  which `core` never reads) in a NIF document. The frontend reports the arrangement when
  Dear ImGui says it changed (`ckLayout`; on the frame after the change, so a project left right
  then keeps it; `io.IniFilename` is nil, so ImGui writes no file itself), in the same frame when a window was shown, hidden or docked (`noteLayout`: a project
  made right after has that window too), and at exit; `persist` saves it as the open project's `layout.nif` a second after a change,
  its only holder: with no project open nothing is saved (a project close leaves the window book at
  the defaults), and a `<config>/layout.nif` an older version left is neither read nor written. The
  start arranges the windows as the layout of the project it opens says (default docking when it has none),
  in one hidden draw, before it shows the main window, so the first picture shown is that arrangement.
  `takeProjectLayout` sets `layoutOnDisk` from the project open job's result. When a save goes to
  the disk thread, `saveArrangement` sets it too. This lets a book returned to the defaults
  overwrite the existing file without a disk lookup on the UI thread.
  Named layouts save the arrangement only. `ckSaveLayout` writes
  `<config>/layouts/<name>.nif`; `ckLoadLayout` and `ckImportLayout` read a file on the disk
  thread. The frontend arranges its windows when `AppState.layoutLoads` goes up
  (`igClearIniSettings`, `igLoadIniSettingsFromMemory`, between frames). Both commands
  leave the live and saved window books in place, even when the chosen file contains a book.
  Import saves the arrangement as a named layout. `ckExportLayout` writes the arrangement
  and saved window book to the chosen file, after the frontend reports the arrangement on
  screen. Presets ship in `assets/layouts/`; a user's layout of the same name
  hides a preset. The main window's own place is in the settings (`window`), not in a
  layout: at start it is opened there when a screen still holds its top edge, made to fit
  the screen it is on when no screen is as large, and opened in the middle of the primary
  screen at its default size when it is off every screen (`core/screens.mainWindowAtStart`;
  the log says what was corrected, and the place it then has is saved). `--reset-windows`
  (`RunOptions.resetWindows`) arranges no layout (default docking) and opens the main window that last way;
  the settings are read as always. **Which windows are hidden** is in the toolkit's text too, in a section
  of the frontend's own (`[viewSEG][Windows]`, `Hidden=` and the windows' IDs), which Dear
  ImGui writes and reads through a settings handler (`ui/imgui/windows`; the conversion of
  that text to the screen's scale is `ui/imgui/layoutscale`): a layout without
  that section (a preset, an earlier build's), or one that does not name a window, shows it.
- **The Window menu** (and View's ticks; `ui/imgui/windows`, the frontend's alone: no command, so agents
  cannot rearrange the user's windows, and what it does is saved as the user's
  arrangement). *Reset the windows* builds the default docking arrangement again.
  Both Reset and *Bring all windows onto this screen* move the main window wholly onto
  its screen and wait up to a few frames for its new place and size. They fit every open
  floating window (the analysis and FFT windows, the reference archive, About, the
  dialogs, and any window that became an OS window of its own) into the main window's
  work area once, shrinking it as needed. One whose least size is larger stands with
  its top left corner inside the work area, its title bar in reach. The windows are found
  from Dear ImGui's own list of the windows it keeps settings for (`windows.floatingWindows`), not from a
  list of ours, so a new kind of window is covered; each
  window's entry shows, hides or brings it forward. A window a layout does not name (one
  a later build added) is docked as a tab beside its neighbours of the default layout,
  else beside the plot; for a few frames after a layout is applied (the desktop's
  windows for those outside the main window report where they are only then), a window
  it puts off every screen is brought onto the main window's screen, and the log says so
  (Dear ImGui itself keeps only 19 pixels of such a window on a screen, too little to
  drag it by). A display removal starts the same check. It waits for pending layout
  reads (`core/app/layoutreads`) and for the last successful load to reach the screen.
  The rules on rectangles (which screen holds a window, whether its top edge
  can be reached, putting it wholly on a screen) are `core/screens`, tested on made-up
  screens.

### Unknown trace starts

When parseSEG reports a trace start delay (`TraceKeys.t0Ms`) as NaN, viewSEG uses
0 ms for that trace. A measured zero remains distinguishable from an unknown delay.
`core/session.newSession` applies `core/unknownstart` to the stored keys of disk and
memory files and keeps the affected indices in file order. `unknownStartCount` counts
them and `startUnknown` checks a zero-based file index. A correlated view consults
its raw file. A session made from other files' traces, whose keys were already set to 0,
is told which source traces were unknown (`carryUnknownStarts`): a receiver or CMP gather
row by row, also when the gather starts at another time and the trace is shifted to it,
and a correlated copy trace for trace. Changing the leap-second table rereads the keys and
reapplies the same rule without changing which traces had an unknown delay.

The recording probe and archived reference reader prepare their own keys. Reads
from headers, including list and range reads on a file without stored keys, apply
the rule to the decoded keys. Receiver times, gain, picks and output built from
keys therefore use the same start as a trace with a recorded delay of 0 ms.
Messages counts the affected traces when a file or gather opens. The inspector and the agent's headers
read use the session's indices for the trace's label. The output log counts affected
traces, for every kind of output: "3 traces have an unknown start time (drawn from 0)."
The correlation job borrows start indices under its file hold and copies them
only into an owned result. A correlated view reads them from its raw source.

### From file to pixels

1. **Open** (interactive job). `openSeismicFile(path, keys = true, progress,
   OpenOptions(cache: path))`, then `saveIndex` if `not f.fromCache`; the job reads the
   gathers and makes the record list's rows (`core/records`: each gather's FFID, CDP,
   source and receiver from its first seismic trace; its seismic, auxiliary and dead
   traces from the keys; the seismic traces the file declares for it, from a SEG-D
   record's channel set descriptors or a SEG-Y file's traces per ensemble), moves the file
   into a `Session` and posts the session. When a relation file (SPS X) is loaded, each
   open file's records are checked against it on a background job (`checkWork`:
   processSEG's `recordCompleteness` per gather, from the keys; `mkChecked`), again for a
   file opened later or another relation file loaded, and the check goes with the
   relation file. No sample is read for any of it. The progress hook is a
   `gcsafe` closure on the job thread that calls `JobContext.progress`. The job also reads
   what the headers say of the coordinates (`summary.coordinateUnits`, `crsText`:
   `Session.crs`, for the join window, which so reads nothing from the file), and the
   Headers window's facts of the file (`summary`, `channelSets`, `crsText`, the file
   headers: `Session.facts`).
2. **Show** (UI). Pointing a panel at a gather bumps its `requestGen` (and `sourceGen`),
   holds the file (`Jobs.hold`) and hands the panel's reader the file, the gather and
   the trace filter. The reader lets go of what it showed (closes its prefetcher, ends
   its hold) and posts the panel's `PanelLayout` (`mkLayout`: positions, samples, interval)
   with the header fields the traces have values for. `AppState` takes it in only if its
   `sourceGen` is still the panel's, and fits the view to it. The reader then sorts the
   traces in layer 0's order (`Layer.order`: display header fields, each ascending or
   descending; none for the file's order) with parseSEG's `sortOrder` over the keys in
   the index, one key at a time, the last first (`core/sorting`), stopping between runs
   of traces when a newer source or order comes, and posts the traces in the order
   shown (`mkOrder`: each position's trace), which the panel keeps (`Panel.shown`) for
   what needs a position's trace beyond the tiles, a Shift + click's range. A position is then the place of a trace
   in that order, so every request, and each tile's traces, keys and header values,
   follow it; no request is served until the sort is done. **A new order** (`ckSort`)
   keeps the file and the view: `AppState` bumps the panel's `requestGen` (its
   `orderGen`), tells the reader (`sortBy`) and asks for the view again; the tiles in the
   old order stay drawn until the first tile in the new one comes, then are dropped, so
   the plot never goes blank (`sorting` says it is waiting).
   A Start time sort can read the vendor start times from the trace headers. A failed
   read completes `mkOrder` with the positions and keys already in use and the read
   error. The panel takes that answer and logs the error only for the current generation.
3. **Request** (UI). The frontend moves the view itself, with `core/zoom` (zoom about
   the pointer along one axis or both, pan, drag, box zoom, a new plot size, the scroll
   bars, all kept within the data: never past the first and last trace or the record's
   start and end (but for the wiggle modes' margin of the edge traces' lobes, the
   overlap's swing past them: `traceMargin`), and in the wiggle modes never more traces
   across than the plot has pixel columns, `Panel.viewLimits`; a new display mode or
   overlap keeps the view where it is (`relimited`); `core` keeps any view it is sent inside too, and a
   record is first shown as wide as those limits allow, from its first trace:
   `fitted`) and `core/scales` (traces
   and ms per inch or cm, at the monitor's
   pixels per inch), and reports what its plot shows (`ckView`: the range in
   positions and the range in ms, and the plot's pixels along each, whichever way it is
   turned: see "One mapping between data and screen" below). The first view of a gesture comes
   with `remember`, and the panel keeps the view it replaces (at most 50) for `ckBack`;
   when `core` sets the view itself (back, the whole gather once it is laid out) it
   bumps the panel's `jumps` and the frontend follows. When the request sent last does
   not hold the view with a whole view more on each side where the data goes on
   (`covers` with `keep = KeepAhead`), `core/viewport.requestFor` makes a new one (but
   while the view itself is in a request not yet answered, it waits for that one, and
   asks again once a tile is taken in, so a key held down does not start a read every
   few frames and finish none): the visible positions plus a view and a half of
   read-ahead on each side (`ReadAhead`), so a step of a whole view (Shift + arrow, a
   click on a scroll bar's track) finds its data on hand, every `stride`-th
   position when zoomed out past a trace per pixel column (density only; never more
   than the pixel columns), the visible samples plus
   read-ahead, kept at `decimation` samples per column (at most two columns per pixel
   row), and the filters' and the display pipeline's margins (`requiredMargin`,
   `decodeWindow`); while the layer filters, whole traces, so that the samples at hand
   stay enough when a corner changes the filters' margin (a narrower ramp has a longer
   one) and a parameter moved never reads the file. The
   read-ahead of a large view shrinks on both axes alike to keep the tile within
   `MaxAheadValues` (64 MiB); the view itself is always read. The
   request carries the new `requestGen`. The reader acts only on the newest note.
4. **Prefetch and process** (reader). A selection-mode prefetcher over the request's
   traces (`uniform = true`, `quickFirst = true`) with the decode window as its sample
   window; per chunk, the low frequencies a geophone lost when the layer restores them
   (`core/geophonefix`), then the layer's **filters** (`core/processing`: DC removal, a low-cut,
   high-cut or band-pass, notches; compiled for the file's interval within Nyquist),
   then the display pipeline (`polarityOp` when every trace is reversed,
   then the layer's pipeline, then the part of the
   display gain that changes the samples: AGC, by default on pre-stack gathers,
   Exponential, Normalized per trace) run in place on the reader's pool
   (`pool.apply`, the rows shared out among its workers), and each row is
   cut to the kept samples and peak-decimated into the tile; when the request asks for
   it (traces wide enough for wiggles, samples decimated), each column's smallest and
   largest sample are kept too, in the order they occur (`core/wiggle.minMaxInto`), so a
   wiggle keeps its peaks (the request asks for them when the layer draws wiggles).
   Before the pipeline, rows
   marked dead in the file are blanked, passed by as failed rows and marked in the tile
   (`Tile.dead`), so they are never drawn and never counted in a level, under any gain;
   samples that are not numbers are set to 0 (processSEG leaves such a row as it is, and
   it would be drawn at its raw amplitude among processed ones), and the log says so once
   per file shown.
   The file's **edits** come with each request (`core/edits`: the gather's killed and
   reversed traces): a killed row is blanked and passed to the pipeline and the level as
   a failed row, so neither sees it; a reversed row's live samples are negated
   (`reversePolarity`, as `polarityOp` does). The samples as decoded are kept
   (`RawCache`, up to 128 MiB): a request for the same traces whose samples lie among
   them (an edit, a gain change, a filter's parameter, raw or processed, a slightly
   shorter view) is served from them, with no prefetcher and no read of the file, in
   blocks of 256 traces (enough rows for every worker of the pool); the tile says so
   (`Tile.cached`), and how many traces it passed to the filters (`Tile.filtered`: the
   request's, so the work follows the zoom, not the file's size). The auxiliary traces
   go through the filters only when the layer asks (`Processing.aux`): processSEG
   passes a row by unless it is live, so the reader gives the filters a view of the
   chunk's keys in which they are (`auxLiveRows`). The display gain that sets each trace's own size (Normalized for each
   trace, AGC) runs on them too (`flowReachesAux`), so an auxiliary trace of 60 000 and
   one of 1 are drawn alike; the other gain types leave them as they are.
   A newer note stops the read between chunks; a tile made from the samples at hand is
   finished first (only a new source, order or stop ends it). **A filter changed again and again**
   (`ckProcessing` frame after frame, nothing else between: `Panel.filterRun`,
   `filterGen`): a tile asked for since the run began is taken in when it is newer than
   those held, though a newer request waits, and the run's requests after the first are
   of the view alone (`requestView(readAhead = false)`), so the plot follows the changes;
   the read-ahead comes back with the next view.
5. **Tile** (reader). A `Tile` (plain seqs, moved through the inbox, borrowed for drawing)
   holds the values (and, for wiggles zoomed out in time, the columns' extremes), the
   display header's values per trace, the edits each row was made with, and its
   `Level`: the RMS, peak and clip percentile of |x| over its live traces that are not
   killed (`panelStats`; a trace marked dead is not live), or over its auxiliary
   traces when it has no live one (a plot of an auxiliary trace alone). The compiler rejects
   copying or duplicating a `Tile`.
6. **Take in** (UI). A tile whose `request.gen` is not the panel's `requestGen` is
   dropped. `AppState` keeps the newest four per panel, and no more than
   `MaxPanelValues` (192 MiB) in all, the oldest dropped first (after a new order, or the
   polarity of every trace reversed, the tiles from before are drawn until the first
   one after the change comes, then dropped: `orderGen`, `samplesGen`; an edit of a
   trace in view is such a change); the first tile after a change of gather or processing
   sets the panel's level: the level is taken over all of the record (`Panel.basis`:
   its first request when that reads all of it, `wholeRecord`; else `recordRequest`,
   every trace or every few, at most `MaxBasisTraces`, read by the reader once the first
   view is drawn, the first tile standing in), whatever the view later, so the
   brightness holds while the user pans; so does a tile of that request
   after a kill or a restore, a filter, a clip percentile or a gain that runs on the
   samples (`relevel`). The reader keeps the samples of that first request apart
   (`basisRaw`, up to `MaxBasisValues`). Zoomed in, the request is another:
   `requestView` asks the reader for the record's level (`askLevel`), which it works out
   once no view waits, from those samples, and posts as a tile without samples
   (`Tile.levelOnly`); another tile stands in only while there is no level at all. The gain type picks the *reference* drawn full black from it (`reference`):
   that level, a Fixed amplitude kept across gathers and files, 1 for traces normalized
   on the CPU, or, for Float, the level of the data in view, taken on the UI thread from
   at most 32 768 of the kept values (killed and dead traces left out) whenever the view or the
   tiles change.
7. **Draw** (UI, `gpu/plotimage`). Each kept tile is uploaded once, as `R32F` textures
   cut to the GPU's size limit (`splitBlocks`), with its columns' extremes when it has
   them and a small texture marking its selected traces, those the map's pointer lights
   up (drawn as the hovered trace), and those it was made with killed or that the file
   marks dead (drawn blank: the background, no wiggle). The tiles are drawn, oldest
   first, into an RGBA image the size of the plot: each tile's area as density (nearest
   trace, linear in time, the scale as a uniform: the gain amount in dB over the
   reference, `displayScale`; a colour-map texture) or as the plot's background, then
   its wiggles, one instanced quad per trace whose fragment shader computes the line's
   and the fills' coverage of each pixel, then its hovered and selected traces again,
   on top. A tile that a newer one covers in view is not drawn at all (`hidden`): it
   would be painted over (four tiles drawn in full cost llvmpipe 52 ms a frame at the
   wiggle limit, one 33 ms). The wiggle shader gets positions and times relative to the
   view's top-left corner (taken in float64), since float32 loses whole traces at
   position 10 000 000. Which of density and wiggles a layer shows depends on its mode
   alone (`drawsDensity`, `drawsWiggles`), never on the trace spacing.
   Everything but the tiles is a uniform, so a change of gain amount, of a type that is
   a scale alone, of the mode, the fills, the overlap or the colours, and a hover, draws
   again at once and reads nothing; a click, or a change of the traces the map's pointer
   lights up, uploads one byte per trace of each tile. An
   image whose inputs did not change is not drawn again; one whose hovered rows alone
   changed draws again only the stripes of the traces the hover left and reached (the
   scissor test; the same draws, so the same pixels), keeping the rest. The frontend shows the image
   in its plot. The CPU twins (`amplitudeAt`, `densityColour`, `traceInk`,
   `densityTint`) are what the shaders are tested against.
8. **Read out** (UI, `core/pick` and `core/readout`). The pointer's screen point goes
   to the data point under it (through the plot's `Turn`), then to the trace drawn there (the newest tile holding
   it), the nearest sample and the value drawn for it, and the trace's keys, which each
   tile carries per row, and the edits the trace was drawn with. Nothing is read from
   the file. The status bar formats the fields the user chose (`Settings.readout`) from
   that `Pick`, blank where a value is not known, and says whether the trace is killed or
   reversed (`editNote`). The trace under the pointer becomes the selection's hover (`ckHover`, a
   survey-wide id: the file's `base` plus the trace's index; `core` finds where it was
   recorded, `hoverAt`, for the map), and a click selects it (`ckSelect`).

| Work | Cancelled or dropped by |
|---|---|
| Open, `ensureKeys`, `bruteStack`, exports | The progress hook returning false: `SegCancelledError` (a cancelled open leaves nothing mapped); a queued job is cancelled before it starts |
| Prefetch | `seek`, which drops the old chunks; a worker drops a stale chunk within 8 traces |
| `pool.apply` | Nothing: a call takes a few ms per panel. The panel thread checks `requestGen` between chunks |
| A panel's tile | A newer note to its reader (between chunks); `AppState` drops a tile whose `request.gen` is not the panel's `requestGen` |
| A spectrum | A newer request of its window, or the window closed (`cancel`), between blocks of traces; `AppState` drops an answer older than the one its window shows, or from before the window was opened (`SpectrumWindow.since`) |

### Spectra

The FFT windows and the live Spectrum panel (`core/spectra`: `SpectrumWindow`, kept by
`AppState`, the live panel first with id 0) ask the spectrum reader for their spectra:
an FFT window once, when it is opened (`ckSpectrum`: the traces, the plot's filters and
visible time then) and again when its time window changes (`ckSpectrumDisplay`); the
live panel after every command and every drained inbox (`followSpectrum`, as
`followInspect` does for the Headers window), only while the frontend says it is on
screen (`ckSpectrumPanel`) and not frozen, and only when what it is of changed: the file,
the traces (the selected ones of the file shown, else those in view, at most 4096 and
128 MiB of samples, spread evenly: `spectrumTraces`), the
time in view, the filters' steps, the killed traces among them. Each request holds its
file (`Jobs.hold`); the reader ends the hold. The reader keeps the decoded samples of the
traces it read, whole, so a filter or a time window changed, or another window of the
same traces, reads nothing from the file, and a pan reads only the traces it brings in
(`Spectrum.read` counts them). Killed traces are left out before anything is read (and
counted); dead, unreadable and NaN-holding traces are left out by processSEG's average
(counted). A reversed trace is multiplied by -1 first (reversed on its own, or every
trace of the file, but not both). Each trace's own filter is applied
and is the raw curve; the processed
curve runs the layer's filters only (`filterPipeline`, shown raw or not) on whole traces,
then cuts the window, so a window inside a trace never sees the filters' edges. An own
filter that runs instead of the plot's leaves the plot's filters off that trace. The answer (`Spectrum`: amplitudes per bin, raw and processed) is plain seqs, moved through the inbox. The frontend turns a
window into a `CurvePlot` (`view/spectrumview`: dB on one reference for both curves, or
linear) and draws it with `ui/imgui/curveplot`, a plot of named curves over one axis that
can be drawn turned (`CurvePlot.along`), for the vibrator analysis's plots too.
The controls' words (label, tooltip, value, availability, the command that sets each) are one
table in `core/spectrumdocs`: the window draws from it and `state`'s `spectrumOptions` part
reads it. The Spectrogram window draws from `core/spectrogramdocs`. The named
`spectrogramOptions` read uses the same table, with current values for each open window.
`core/plotdocs` holds the Envelope and Correlation windows' tables
for their named reads, and the Reset and Freeze rows every plot window shares: Reset's label
and tip come from `core/optiondocs`, Freeze's from `core/spectrumdocs`. A reference row's
`whyNot` there is the reason the window's answer holds (`AnalysisResult.notUsed` of an
envelope, `problem` of a correlation), never words taken out of the note the window draws.

**Killed traces hidden** (`Settings.hideKilled`): the reader leaves them out of the
positions as it applies the trace filter (`ReaderSource.hidden`); after every change,
`followHidden` compares each panel's gather's killed traces with those its reader leaves
out (`Panel.hidden`) and shows the gather again when they differ (a kill, a restore, an
undo, the setting), at the same scales and positions (`newSource`, `carried`).

**Only the traces in the template** (`TraceFilter.templateOnly`, remembered as
`Settings.plot.templateOnly`): one more condition of the same hidden set (`hiddenOf`). It
adds the record's seismic traces the template does not list, found by the map filters' record
check (`recordQc`, `hits[mfUnlisted]`; `followRecordQc` runs it while a panel asks), once
that check is of the record shown with its traces matched to stations; before that, and for
a record with no template, nothing is added. While the check has not answered for the
record shown (`templatePending`), the record is not read at all (`Panel.templateWait`; the
picture says it waits, `wait` treats it as busy) and is read once, with the unlisted traces
left out, when it has: no layout of the whole record is ever seen. A check that failed, was
stopped or found no template is an answer: every trace is read. `templateView` tells the
strip and the title.

### One mapping between data and screen

A panel's view is in data coordinates, a span of positions and a span of ms, with the
plot's pixels along each (`Viewport.columns` along the positions, `rows` along time),
whichever way the plot is turned. Where those two axes lie on the screen is the plot's
`Turn` (`core/orientation`), chosen by layer 0's `DisplaySettings.orientation`: **time
down** (the positions across from the left, time down) or **time across** (time across
from the left, the positions down from the top, or up from the bottom with
`FirstTraceAtTop` false), and which way a positive amplitude swings along the positions
(`Turn.swing`). Every place where the plot meets the screen goes through it, and nothing
else knows which way the plot is turned:

| Where | Through |
|---|---|
| The plot's size | `sized`: its width and height in pixels to its pixels along each data axis |
| The pointer | `dataAt` (the pick, the zoom's anchor, a box zoom), `screenAt` (the display header's labels, the cursor's line and boxes) |
| Drags and keys | `dataDelta` (a move on the screen as moves along the data axes: a drag, the arrow keys), `axisAlong` (the data axis a screen axis shows: zooms along one axis, a box, the scroll bars) |
| The scroll bars | `thumbOf`, `scrolled`, `paged` with the turn: the thumb measured from the end of the track where the data starts on the screen |
| The image | `screenSize` (the image's width and height), `ndcOf` (density's quads), `ndcMap` (the wiggle shader's vertices), `screenRect` (a hover's stripes), `WiggleStyle.swing` (the wiggle shader and `traceInk` mirror each wiggle about its baseline) |

So the limits, the wiggle mode's zoom-out limit, the scales, a request's stride,
decimation and read-ahead (`requestFor`, `covers`), the tiles and their textures are the
same for either orientation. A turn (`ckDisplay` with another orientation) keeps the
view's spans and swaps its pixels along the two axes, and the frontend reports the real
ones in its next `ckView`; zoomed in, nothing new is read.

### Calls by thread

| Call | Thread | Returns; buffer owner |
|---|---|---|
| `openSeismic`, `saveIndex`, `summary`, `channelSets`, `gathers`, `crsText` | interactive job | A move-only `SeismicFile`, kept in the `Session`; owned copies |
| `close` | UI, once a job holding the file exclusively has ended | Unmaps the file |
| `ensureKeys`, `applySurvey` | job, exclusive | Bump `keysRevision` |
| `parseSps` (a chunk at a time), `addSps` (its relations), `parseP1`; the index's keys in memory (an open file's positions, `traceLayer`; `readOwnKeys` only for a file left without a layer after its keys changed) | interactive job | A `SurveyLayer`, moved to the UI thread (`mkSurvey`; from a join's job with its revision, `mkJoined`) |
| `addSps` (a chunk at a time), `parseP1` and `addP1`; `readTraceKeys`, then `joinStations` and `applySurvey` on copies of the keys (`planJoin`) | interactive job (a join's first) | A `SurveyGeometry` and a `JoinPlan`, moved to the UI thread (`mkJoining`) |
| `joinStations` (a copy of a hovered trace's keys) | UI | Fills the copy's stations from a loaded relation file |
| `newPrefetcher`, `seek`, `nextInto`, `tryNextInto`, `recycle`, `close` | panel reader (the thread that made it) | `PrefetchChunk.samples` is the caller's until recycled |
| `rowsOf`, `traceKeys`, `maxSamples`, `isSeismic` (the index in memory) | panel reader, while it holds the file | Views and copies of keys; nothing changes the index while the file is held |
| `chunkMeta(c)`, `flow.compile`, `requiredMargin` | panel | A view of `c.rows` (no copy); a plan owned by the panel |
| `pool.apply(plan, raw, processed, meta)` | panel (blocks) | Writes the caller's `processed` |
| `traceStatsInto`, `panelStats`, `moveoutColumnsInto`, `checkGeometryInto` | panel | Fill the caller's seqs; ticks and flags tagged with `keysRevision` |
| `readTracesInto`, `readTraceKeys`, `traceFieldColumnInto` | any | Fill the caller's buffer |
| `summary`, `channelSets`, `crsText`, `fileHeaders`, `textHeader`, `extendedTextHeaders`, `copyBytes` (the Headers window's facts of a file) | interactive job (open) | Owned copies, kept in the `Session` |
| `traceHeaders`, `recordHeaders`, `copyBytes`, `readTraces`, `traceKeys`, `joinedGroups` (the Headers window's record and traces) | Headers reader (`core/inspector`), holding the file | Owned copies, moved to the UI thread (`mkInspected`) |
| `traceField` | UI | Owned copies |
| `traceFieldColumnInto`, then `sortOrder` (a sorted view) | job | A `seq[int]` selection |
| `rowsOf(list)` keys, then `sortOrder` (a panel's order, `core/sorting`) | panel reader, while it holds the file | Positions: a `seq[int]` of trace numbers |
| `pool.pickInto`, `fitBreakLine`, `traceAmplitudeInto`, `recordAmplitude`, `windowSnrInto`, `windowPowersInto`, `unitSnrDb`, `traceRolesInto`, `recordCompleteness`, `addFold`, `preplotFold` | job | The caller's seqs; a `FoldMap` (moved, never copied) |
| `averageAmplitudeInto`, `toDbInto` | spectrum reader (`toDbInto` on the UI thread, per frame, over a window's bins) | The caller's `amp`, `db` |
| `bruteStackInto`, `finishBruteStack`, `writeStack` | background job | The job owns the accumulator and section. Its reply carries a path and summary. |
| `writeHeaderPatch`; `openEditor(move f)`, `release(move ed)` | job (the editor: exclusive) | A patch file; the editor owns the file until `release` |

### Thread-safety rules

- **Shared reads.** `readTraces`, `readTracesInto`, `readTraceKeys` and
  `traceFieldColumnInto` may run on several threads at once on one file, and each thread
  may make, use and close its own prefetchers (parseSEG 0.10 or later). Threads hold a
  `ptr SeismicFile`, so a `Session` is a `ref` with a stable address.
- **One thread at a time:** every other call on a `SeismicFile`, and every `HeaderEditor`,
  `SeismicWriter` and `SurveyGeometry`. The open job makes these calls before it publishes
  the file; after that, only the UI thread does.
- **Exclusive:** `ensureKeys`, `applySurvey`, `openEditor` and `close`.
  The session first cancels its jobs, closes its prefetchers and waits, without blocking
  the UI thread: the call runs in (or, for `close`, after) a job that names the file in
  `JobSpec.exclusive`, which starts only once no job reads the file and no reader holds
  it (`hold` / `release`). Afterwards it
  makes new `rowsOf` views and prefetchers (a prefetcher made before `ensureKeys` never
  gets keys) and marks processed buffers and overlays stale. Raw samples stay valid.
- **Views.** `TraceRows` and `ChunkMeta` hold raw pointers into the index. They may be
  copied to other threads, and stay valid while the file is open and its index is
  unchanged. The list given to `rowsOf(f, list)` must outlive them.
- **Plans** are immutable but hold seqs, so they are passed by pointer, never copied
  across threads. Each thread that calls `plan.apply` has its own `Workspace`.
- **Tensors** are reference counted without atomics: none is shared between threads. Only
  `Tile`s and moved results cross a thread.
- **Buffers.** `tryNextInto` and `recycle(move c)` give a chunk's buffer back for reuse;
  keep no raw pointer into it. Chunks kept in the raw cache are recycled only when evicted.
  A `quickFirst` chunk is a view of a whole chunk buffer: `clone` it before caching it.
- **The pool** runs one job at a time, and a second caller waits. A long job therefore uses
  `plan.apply` with its own `Workspace` instead of holding the pool.

### Core types

What `core` holds (`core/command`, `core/appstate` which owns `AppState`, and `core/state` with the modules it re-exports). Ids are `distinct int` and
never reused; 0 (`NoSession`, `NoPanel`) names none.

```nim
type
  Selection = object         # core/selection: read by the trace panel, the map, the header table
    hover: int = -1          # survey-wide trace id under the plot's pointer; -1: none
    hoverAt: seq[PointRef]   # where it was recorded: its source and receiver, every layer
    hoverPoints: seq[PointRef] # the points under the map's pointer
    hoverTraces: IntSet      # the open files' traces recorded there: the plot lights them up
    hoveredRevision: int     # bumped when `hoverTraces` changes
    selected: IntSet         # survey-wide trace ids: the file's base + the trace's index
    anchor: int = -1         # the trace clicked last: where a Shift + click's range starts
    pointAnchor: PointRef    # the point clicked last: where a range along its line starts
    activeGather: GatherRef  # (file: SessionId, gather: int = -1)
    revision: int            # bumped on every change
    points: seq[PointRef]    # points selected on the map (with `pointKeys` to find them)
    selectedRevision: int    # bumped when `selected` or `points` changes (a hover does not)

  Session = ref object       # core/session: an open file; workers may hold a ptr SeismicFile
    id: SessionId
    base: int                # survey-wide id of trace 0; bases are never reused
    path: string
    size: int64              # the file's size and time when the open finished
    modified: Time
    file: SeismicFile        # parseSEG, move-only
    gathers: seq[Gather]
    records: seq[RecordRow]  # core/records: one row per gather for the record list: what
                             # tells it apart; its seismic, auxiliary and dead traces; the
                             # seismic traces the file declares for it; the stations a loaded
                             # relation file plans and those missing (`setChecks`)
    checkedAgainst: string   # the relation file the records were checked against
    crs: FileCrs             # what its headers say of its coordinates: units, CRS text
    facts: FileFacts         # core/headers: what the Headers window's Summary and File
                             # headers show of it, read with it

  FileList = object          # core/filelist: what the Files window lists
    title, folder: string    # the folder listed ("" for files chosen one by one)
    entries: seq[FileEntry]  # path, name, kind (SEG-Y, SEG-D, SEG-2, SPS S / R / X / O, P1:
                             # core/filekinds), size, modified,
                             # status (steady, writing, incomplete), isNew
    changes: seq[EntryChange] # the newest changes of `entries`, for the file table
    others, unreadable: int  # files not listed
    scanning: bool
    gen: uint64              # bumped by each listing; a scan's messages carry it
    chosen: string           # the file the main panel shows or is opening
    failed: seq[string]      # files that could not be opened

  Panel = object             # core/panels
    id: PanelId
    shows: PanelShows        # traces, spectra or f-k: with layer 0's filter, it names the
                             # window ("Seismic", "Aux", "FFT", "F-K": windowTitle)
    layers: seq[Layer]       # drawn in order; layer 0 is the one gather navigation moves
    header: HeaderChoice     # the display header's rows: automatic, or the user's fields
    requestGen: uint64       # bumped whenever the panel needs new data; tiles carry it
    sourceGen: uint64        # requestGen when layer 0's source last changed; layouts carry it
    layout: PanelLayout      # from the reader: positions, samples, interval, t0
    view: Viewport           # what the plot shows (ckView)
    back: seq[Viewport]      # the views before the last gestures, for ckBack (at most 50)
    jumps: int               # bumped when core sets the view (back, a new gather): the UI follows
    pending: ReadRequest     # the request sent last
    level: Level             # RMS, peak, clip percentile: the first tile's after a change
    viewLevel: Level         # Float: the data in view
    orderGen: uint64         # requestGen when layer 0's order last changed
    samplesGen: uint64       # requestGen when its samples last changed (polarity, edits)
    relevel: bool            # the next tile sets `level` again (a kill or a restore)
    carry: Viewport          # the view of the gather before, until the next is laid out
                             # and shown at the same scales (zoom.carried)
    shown: seq[int]          # per position, the trace's index in its file, in the order
                             # shown (from the reader: mkOrder); a Shift + click's range
    revision: int

  Layer = object             # one is the usual case; more are overlays
    source: LayerSource      # lsRecord (file, gather) or lsGenerated (a processSEG SweepSpec)
    filter: TraceFilter      # seismic / auxiliary, channel sets, channels, components
    order: seq[SortKey]      # display header fields, each ascending or descending; empty:
                             # the file's order (SortPresets: the plot window's buttons)
    pipeline: Pipeline       # processSEG operations; empty shows raw samples
    reversed: bool           # every trace's polarity reversed: polarityOp runs first
    display: DisplaySettings # the orientation (time down or across), density, wiggle or
                             # wiggle over density, the fills (positive,
                             # negative), the trace overlap, "paper", theme or own colours,
                             # gain type (automatic, none, fixed, normalized, exponential,
                             # float, AGC) and its settings, gain amount in dB, clip
                             # percentile, overlap
    processing: Processing   # core/processing: the filters (DC removal, low-cut, high-cut
                             # or band-pass corners, notches with harmonics), raw or
                             # processed, the auxiliary traces filtered or not; kept with
                             # the layer, so it goes to the next record and file. Fresh
                             # layers take ProjectDoc.processing with session overrides
                             # from PlotChoices. Project and file filters share the
                             # writeProcessing and readProcessing codec.

  CommandKind = enum         # core/command: every user intent, the only way state changes
    ckOpen, ckBrowse, ckShowFile, ckShowTrace, ckClose, ckCancelJob, ckReorderJob,
    ckRemoveJob, ckGather, ckView, ckDisplay, ckHeader, ckSort, ckFilter, ckProcessing,
    ckReverseAll, ckBack,
    ckEdit, ckUndoEdit, ckRedoEdit, ckClearEdits, ckExportEdits, ckImportEdits,
    ckFileMemory, ckForgetFiles, ckHover, ckSelect,
    ckClearSelection, ckSettings, ckExportSettings, ckImportSettings, ckResetSettings,
    ckLayout, ckSaveLayout, ckLoadLayout, ckExportLayout, ckImportLayout, ckExportLog,
    ckLoadSurvey, ckUnloadSurvey, ckMapView, ckMapBack, ckMapLayer, ckSelectPoints,
    ckHoverPoints, ckShowPoints, ckJoin, ckSelectUnmatched, ckRetry, ckStopReading, ckPrepare,
    ckInspect
  Command = object           # one of them: its kind and fields, and its origin
    origin: CommandOrigin    # coWindow (the default) or coAgent: what is saved (`keeps`)

  JobInfo = object           # core/jobs: what the Jobs window and the status bar show
    id: JobId
    spec: JobSpec            # title, lane (jlInteractive, jlBackground, jlHashes,
                             # jlPeeks), reads, exclusive, cancellable
    state: JobState          # jsQueued, jsRunning, jsDone, jsFailed, jsCancelled
    progress: JobProgress    # done, total, phase, since (the phase's start)
    error: string
    cancelRequested: bool
    queuedAt, startedAt, finishedAt: MonoTime

  Msg = object               # core/inbox: from a worker to the UI thread
    job: JobId
    case kind: MsgKind
    of mkOpened: session: Session  # moved, never shared
    of mkLog: entry: LogEntry      # time, severity, source, text, location, offset
    of mkLayout: panel, sourceGen, layout, known   # from a panel's reader
    of mkOrder: orderPanel, orderGen, positions    # the traces in the order shown, from it
    of mkTile: tile: Tile          # moved, never shared
    of mkRead: purpose, readPath, content, readError # a document the disk thread read
    of mkListed: listGen, listed, others, unreadable, listDone, listFolder, listChosen,
      listLooked                   # with listDone: every file looked at, for the watch
    of mkWatched: watchGen, watched, watchProblem, problemChanged # what a look found changed
    of mkSurvey: layer: SurveyLayer # a survey file read, or an open file's positions; moved
    of mkChecked: checkedSession, against, againstLayer, keysRevision, planned,
      plannedMissing, unlisted, duplicates # an open file's records against relation records
    of mkJoining: planSession, geometry, plan, joinSurvey # survey files read for a join, its plan
    of mkJoined: joinedSession, stats, changed, joinedRevision, joinedLayer, heldAtJoin # a join
      # done, with the file's Recorded layer when the join made it again; moved
    of mkInspected: inspected: Inspected # the Headers reader's answer: a SEG-D record's
                                 # headers, the chosen traces' fields and samples; moved
    # to come: mkResult (FoldMap, QC rows ...)

  AppState = object          # move-only; owned by the UI thread
    log: MessageLog          # core/log: bounded (10 000 by default), oldest dropped, serials
    selection: Selection
    panels: seq[Panel]       # MainPanel first
    sessions: seq[Session]
    files: FileList          # the file list
    edits: Table[string, FileEdits] # core/edits, per file's path: the traces killed and
                             # reversed, all reversed, as shown and as kept, and the
                             # session's history of steps (undo, redo)
    records: StoreThread     # the records database of now: a writable project's own, or the user's
    lists: ListSync          # core/app/listsync: the project's station moves and trace rules
                             # with that database: read yet (edits wait), a write owed
    verdicts: PickState      # core/app/pickstate: verdicts waiting for a file's content
                             # or for a confirmation from the database
    remembered: PathList[Remembered] # per file opened: its stamp and where it stands
    bound: Table[int64, Bound] # per content open files are bound to: its revision, the write in flight
    namedFiles: NamedFiles   # survey probes outstanding for the current project
    survey: SurveyState      # core/app/surveystate: the survey's own data, held as one field
                             # before `jobs`, so it is destroyed after them:
      layers: Survey # core/survey: the survey files loaded, the open files' and shot logs'
                      # positions
      loading: seq[Loading] # the jobs that fill the survey
      droppedLoads: seq[JobId] # cancelled survey loads whose posted layers must not be taken
      loadSerial: int # last serial given to an ask or a layer taken
      checking: seq[tuple[job: JobId; relations: ref SurveyGeometry]] # relations held for checks and O-record derivations
      leftChecks: seq[tuple[job: JobId; relations: ref SurveyGeometry]] # cancelled checks still running
      joining: Joining # the join under way
      joins: seq[Joined] # open files joined with survey files, and how
      joinReports: JoinReports # core/app/joinreports: last join to end and last direct
                               # import
      batchSurvey: SurveyHolds # geometries and other objects held for jobs, and the join kept for the next scan
      qcHeld: seq[tuple[job: JobId; relations: ref SurveyGeometry]]
        # relations and stations geometry held for record QC (the file's join's, else the
        # project's survey)
      saidPositions: HashSet[string] # open-file position problems already reported per folder
      surveyLeave: SurveyLeave # project close or open held until survey work ends
      surveyDbJobs: seq[JobId] # accepted survey reads and database writes still listed:
                               # while one is, survey commands are refused and a project
                               # close or open waits (`surveyLeave`)
      surveyCount: SurveyCount # core/app/surveycount: X files and relations last submitted
                               # to the records database
      unread: seq[string] # originals awaiting the project's survey restore
    map: MapState            # core/mapstate: the map's view, the views before it, the
                             # layers hidden; follows the survey
    compare: CompareState    # core/app/comparestate: the compare window's two slots,
                             # how B is aligned, the picture of both
    lastTraces: LastTraces   # core/app/lasttraces: what identifies the traces selected
                             # last, and where each plot's record has them
    recordsPage: RecordsPage # core/app/recordspage: File memory's look at the records
                             # database itself: what it holds, the compaction plan, the
                             # compaction under way
    jobCounts: JobCountsState # core/app/jobcountsstate: the job counts' previews, one
                             # scan for a selection that Missing and Quality both read,
                             # retired when its last reader leaves, it is cancelled or
                             # the project is left; and the Database tabs' pages
                             # (core/app/jobcounttabs)
    shotTable: ShotTable     # core/app/shottable: the shot table's view, its load and edit history
    crs: CrsState            # core/app/crsstate: survey header units, the library's
                             # list, the run's system and the choices still waiting
    relaunch: Relaunch       # core/app/lifecycle: a project change as a new start, once
                             # asked for: the project, the make job it waits for,
                             # passed on by core/app/relaunch
    refIndexAsk: RefIndexAsk # core/app/refindexask: a window's reference stores and
                             # generates in flight, the last one whose archive index
                             # could not be read (the window's "Overwrite index")
    shotImport: ShotImport   # core/app/shotimport: shot-log imports between their read and
                             # their merge into the shot table, with the Remove/Keep question
    inbox: Inbox             # Poster handles for workers; freed with the last handle
    disk: DiskIo             # core/diskio: the session log, settings and layouts, off this thread
    messageFile: MessageFile # core/app/messagefile: this run's messages file in the
                             # project's Logs folder, and the serial handed over
    watch: FolderWatch       # core/watch: the folder listed and the open files, looked at
    indexCache: string       # the folder of parseSEG's index caches; "" for none
    settings: Settings       # in effect: the user's, with what agents changed this session
    kept: Settings           # window changes and the keep-level option commands'
    tiles: seq[seq[Tile]]    # per panel: the newest four, oldest first
    inspection: Inspection   # core/inspector: what the Headers window has on screen, the
                             # traces its Trace tab is about, its reader's newest answer
    jobs: Jobs               # destroyed after the readers, before the sessions
    readers: seq[PanelReader] # per panel; they stop (and end their holds) before the jobs
    inspector: Inspector     # the Headers reader; declared last: it stops first
    leftInspectors: seq[Inspector] # Headers readers left stuck in a drive, until they end

  Settings = object          # core/settings: changed only by commands; settings.nif
    theme: string            # the theme file; "" follows the system
    window: WindowPlacement  # x, y, width, height (0: never saved), maximized
    recentFiles, recentFolders: seq[string] # newest first
    plot: PlotDefaults       # display, order, display header for a new plot window
    scale: ScaleUnits        # per inch or per cm; time as ms per length or as speed
    calibrations: seq[Calibration] # per monitor (its name and size): pixels per inch
    readout: seq[ReadoutField]     # the status bar's fields, in order
    sortPresets: seq[SortPreset]   # the sort drop-down's presets
    customOrder: seq[SortKey]      # the user's own keys, used last
    messages: MessagesView         # the Messages window's toggles: auto-scroll, hidden severities
    cursorLine: bool               # the plot's cursor time line is on
    files: FilesView               # the Files window: followLatest
    map: MapOptions                # the map: where the point under the pointer is described,
                                   # the unit of its lengths (the survey's, or m, ft, ftUS)
    join: JoinOptions              # the geometry join's options, as set last
    headers: HeadersView           # the Headers window: the tab and Trace tab shown, Follow
                                   # the pointer, As displayed, the columns shown

  Pick = object              # core/pick: what lies under the pointer
    inside, found: bool      # over the plot; a tile holds the trace there
    at: DataPoint            # positions and ms
    sample, position, trace: int   # -1 when not known
    keys: TraceKeys          # NaN where not known
    amplitude: float32       # as drawn; NaN when not held
    binned: int              # samples behind it, zoomed out
    edits: set[TraceEdit]    # the trace's edits, as drawn: killed, reversed
    joined: set[JoinGroup]   # the groups of its keys a geometry join gave

  SurveyLayer = object       # core/survey: where one file's sources and receivers are
    id: SurveyLayerId        # never reused
    origin: LayerOrigin      # an open file's traces, or a survey file
    kind: FileKind           # SPS S / R / X / O, P1, or the seismic file's standard
    path, name: string
    session: SessionId       # traces: the open file, its `base`, its `keysRevision`
    points: array[PointRole, PointSet] # sources, receivers: a SpatialIndex (positions in
                             # its order), elevation and station per point
    counts: array[PointRole, Positions] # given, placed, missing, zero, merged, replaced,
                             # moved, without a station
    relations: SurveyGeometry # survey files: X / O records, as parseSEG's join reads them
    gridUnit: GridUnit       # survey files: what the SPS header says the units are
    bounds: Bounds
    levels: array[PointRole, PointLevels] # core/maplod: the map's levels of detail, the
                             # positions for the GPU, the points' typical spacing

  Tile = object              # core/tiles: one request's samples, moved, never shared
    id: uint64               # given when taken in; the GPU keys its textures on it
    panel: PanelId
    request: ReadRequest     # first, count, stride, firstSample, samples, decimation, gen
    dtMs, t0Ms: float64
    columns: int             # values per trace
    data: seq[float32]       # count × columns, trace by trace
    envelope: seq[float32]   # with request.envelope: each column's extremes, 2 per column
    traces: seq[int]         # per row: the trace's index in its file
    keys: seq[TraceKeys]     # per row: its keys, for the readout
    fields: seq[HeaderField]
    header: seq[seq[float64]] # per field, one value per trace
    edits: seq[set[TraceEdit]] # per row: the edits it was made with; empty for none
    dead: seq[bool]          # per row: marked dead in the file (drawn blank); empty for none
    level: Level             # RMS, peak, clip percentile of |x| over the live traces
                             # that are not killed
    cached: bool             # made from the samples the reader held, not read
    raw: seq[float32]        # with the raw amplitude field on: the file's own samples, cut
                             # and decimated as `data` (before polarity, edits and gain)
    joined: seq[set[JoinGroup]] # per row: what a geometry join gave its keys; empty for none
```

**Undo and redo: a history of the edits' steps.** Edits to traces (kill, reverse
polarity, reverse all) are lists kept beside an untouched file (`core/edits`,
`AppState.edits`, by the file's path and the trace's index in it, so they outlive the
file's session when the user steps away and back; remembered across runs by the file's
identity, above). Each change is a step (`EditStep`: what each list gained and lost, and
the polarity of all traces before and after); `ckUndoEdit` takes the newest back and
keeps it for `ckRedoEdit`; a new change drops the steps undone; `ckClearEdits` and an
import are steps too; at most `MaxSteps` (1000) a file. The history is the session's: it
is not saved. The lists come twice, as shown and as kept: a step reaches what is kept
only when `stores` says so (a window's, or an agent's from level keep up; at change shown only),
and an undo or a redo by the user applies the step's additions and removals to what is
kept as well. Header edits are a patch, undone by removing an entry; views have "back".

## Agent control

An agent (any client of the Model Context Protocol, MCP: Claude Code, Claude Desktop, an
editor) can operate the running program while the user watches. It is a third front end
beside the windows and the tests: it posts the same `Command`s the windows post and reads
the same `AppState`, so what an agent does happens on screen, and `core` does not change
for it. How to turn it on and connect a client, and the tools, are in `agent-control.md`.

### Where it sits

`src/viewSEG/remote/` imports `core` (and parseSEG, for a trace's header rows) and nothing
above it; `tests/tlayers.nim` checks that, and that nothing below imports it.

| Module | Holds |
|---|---|
| `remote/protocol` | JSON-RPC 2.0 framing (one message per line), bounded reading and parsing, the MCP handshake, tool discovery and prompt discovery and retrieval |
| `remote/prompts` | The static catalogue of shipped guides, with Markdown embedded at compile time |
| `remote/schema` | JSON for core's types, the command tool's schema and decoder, made from `Command` |
| `remote/tools` | The five tools, answered from `AppState` on the UI thread |
| `remote/server` | The server thread: the socket, its clients, the queue of calls between the threads |
| `remote/control` | What the frontend owns: start, stop, `serve` once per frame, the sign's state |
| `remote/client` | The other end: `--mcp-stdio` (the bridge an MCP client starts) and `--mcp-call` |

The frontend owns an `AgentControl` beside its `AppState`. It calls `serve` once per frame,
after the frame is rendered and before the buffers swap, with two hooks only a toolkit can
give (`Frontend`): `shoot`, the pixels of a part of that frame, `drawnView`, the view the
plot image was last drawn for, and `showView` and `showMapView`, a view shown in the plot
or the map as the user's pan or zoom would (each window owns its view: a view set in
`core` alone is undone by the window's next report). It also gives `start` a PNG encoder, which runs on the server thread.

### A call, from the socket to the frame

1. **Server thread** (`remote/server`). One thread `poll`s the listening socket, its
   clients and a wake pipe. It reads, cuts the bytes into lines, and parses each with
   the bounds below. It answers `initialize`, `ping`, `tools/list`, `prompts/list` and
   `prompts/get` on the server thread. Notifications are silent.
   A `tools/call` becomes a `Call` (the client, a serial,
   the request's id as JSON text, the tool, its arguments as JSON text), queued under
   the queue's lock. It never touches `AppState`.
2. **Frame boundary** (`remote/control`, UI thread). `serve` takes what was queued (a
   swap under the lock, as `drainInbox` does) and answers the calls in turn, at most 8
   a frame: `command` is decoded and given to `apply`, as a window's command is; `state`
   and `headers` read the accessors; `screenshot` has the frontend read the pixels
   back (a few milliseconds), and the server thread scales them down and encodes the
   PNG (`pictureAnswer`, with the frontend's `PngEncoder`); `wait` is kept and
   looked at every frame until it holds on two frames in a row (a job that ended
   between a frame's inbox and its answers has what it posted taken in by the next
   frame's) or its time is up. Once a call has applied a
   command, the calls after it wait for the next frame, so they see its effect drawn;
   at most one screenshot is taken a frame. Each answer, JSON text, goes back under the
   lock, and a byte on the wake pipe has the server thread write it out.
3. **Only strings cross.** Each side parses what it reads itself; no `JsonNode` (a `ref`)
   leaves the thread that made it (ORC, "ORC across threads" above).
4. **Nobody waits for the other.** The UI thread only swaps queues (the wake pipe and the
   stop are modelled in `docs/models/agentwake.nif`: no wakeup is lost, even with the pipe
   full and poll's timeout left out). The server thread
   gives each call a deadline (60 s; a wait's own time plus 10 s) and answers an error
   when it passes; an answer that comes later is dropped, by its serial. A successful
   Open inspection waits for its restart reply to be queued within the deadline before
   requesting the restart. At the deadline, the UI cancels a pending Open inspection
   and frees the project job slot so another Open can proceed. The server takes the
   deadline sample as it drains replies, so a reply queued in time takes precedence over a timeout.
5. **What the user sees.** For tool calls handled by the desktop, the UI thread writes
   commands and failures to Messages (source `agent`). A read-only call
   (`state`, `headers`, `screenshot`, `wait`), a connection, a
   disconnection or a refused message like one written less than `QuietFor` (10 s) before,
   by the same agent's name, is counted, and the count written when that time has passed,
   so an agent that polls does not bury the user's messages. The status bar shows a sign,
   first in the bar so nothing pushes it out of view, while the server listens, and
   another while a client is connected.

### Transport: a socket, and the program as its own stdio bridge

Messages are JSON-RPC 2.0, one per line, which is the framing of MCP's stdio transport,
over a **Unix-domain socket**.

- **Why a socket.** The user runs the program on the desktop, and agents often run in a
  devcontainer that shares only the repository folder with it. Loopback TCP is not
  shared between the two (each has its own network namespace), and a port is open to
  every program on the machine. A socket is a file: it is reachable wherever its folder
  is (a bind mount included), and file permissions guard it.
- **Where.** The path given (`--mcp=<path>`); else next to the executable when its folder
  is writable (`bin/viewSEG.sock` for a build in the repository, whose `bin/` is inside
  the shared folder, so the program on the host and a client in the container find the
  same socket with no path given); else `$XDG_RUNTIME_DIR/viewSEG/viewSEG.sock`; else
  the cache folder. `--paths` prints it.
- **The bridge.** MCP clients start a server as a subprocess and talk to it on stdio:
  `viewSEG --mcp-stdio[=<path>]`, the same binary, is that subprocess. It answers the
  handshake, tool discovery and both prompt methods itself. On the first tool call it
  connects (and again after the program restarts), sends the client's own `initialize`
  on, then relays tool calls and answers. While no program listens, a tool call returns
  an error saying how to start it. Prompt discovery and retrieval are available immediately.
- **From a shell.** `viewSEG --mcp-call[=<path>] <tool> [<arguments>]` makes one call and
  prints its text; `--png=<file>` writes an image it returns to that file (for scripts and
  for checking a change in the running program).
- **Windows** is not built yet: Nim's `std/net` has no `AF_UNIX` there. What is left:
  Windows 10's `AF_UNIX` through Winsock, or a named pipe, behind the same framing; the
  options say it is not available.

### What keeps it safe

- **Off by default.** No thread and no socket until `--mcp` or Tools > Agent control turns
  it on, for that run only (it is not a setting); turned off, its clients are disconnected
  and the socket removed.
- **The level.** Agent control runs at `AppState.agentLevel`. The settings file holds
  `Settings.agent.level` (default keep); a project does not. `--mcp-level=look|change|keep|write`
  sets the live level for one run and does not write the settings file. Only a window sets
  the saved level (`ckAgentLevel`); an agent cannot.
- **Local only.** The socket's mode is 0600 (its owner only), in a folder made 0700 when
  the program makes it; the client's user id must be the program's (`SO_PEERCRED` on
  Linux, `getpeereid` elsewhere), and the bridge and `--mcp-call` take only a server of
  their own user (one another user listens with could feed an agent what it likes).
  Never a network port. Any program of the user's can connect while it is on: in a
  container sharing the socket's folder, any program running there as the user's id.
- **The path.** A socket left by a run that crashed (nobody listens on it) is replaced;
  one another program listens on is left alone and the start refused; anything that is
  not a socket is never removed. The socket is removed at shutdown.
- **Bounded.** 4 clients; a message of 1 MiB at most (a longer one is answered with an
  error and its client disconnected); JSON nested 64 deep at most, checked before
  it is parsed, and no comments (`std/json` skips them, and one could hide brackets from
  the check); 16 calls in flight per client; 64 MiB of answers
  waiting for a client to read them (one that does not read is disconnected); a
  screenshot of 16 MiB at most. Bad input gets a JSON-RPC error, never an exception out
  of the thread.
- **What an agent may do.** The commands that change what is shown: open, browse, show a
  file or a trace, close, the jobs, gathers, the view, display, display header, sort,
  trace filter, polarity, back, the trace edits, hover and selection, survey files, and
  the map's view, layers, points selected and hovered (what a user does in a window).
  A relative path in a command is read against the program's own folder, which an agent
  elsewhere (a container) can name, unlike the program's absolute paths.
   The door admits by the live level. What the project stores (the survey, the shot-log
   copy, and removing or clearing either) is a keep. A write of a file outside the project
   (the exports, a new project, a reference stored or removed)
   is asked at write and not done until allowed; below write the level sentence refuses it. Still
   refused at every level: saving or importing a layout, a settings reset (which keeps a
   backup), exporting or importing edits and forgetting files (`ckExportEdits`, `ckImportEdits`, `ckForgetFiles`: the
   store is the user's), and the user's preferences and window arrangement
   (`ckSettings`, `ckImportSettings`, `ckLayout`, `ckLoadLayout`). Trace edits are the lists beside the file
  (`core/edits`): a loaded file is never changed, and an agent's are kept with the file
  at keep and write, for the session only at change (`FileEdits.kept`).
  The `command` tool marks each command it gives as an agent's (`origin: coAgent`).
  Panel display, display header and sort become the defaults for new plots in this
  session. Opening a file updates the session's recent files. The `map filters` command
  updates the Map window. The `report options` command updates a report window’s folder scan
  choices, `noise options` the noise exclusion area, `headers options` the Headers
  window's saved options, `shot log options` the Shot log window's follow tick and `component colours` the four component colours. At keep or write these commands save in `settings.nif`. An agent's Files window sort, filter,
   controller or vibrator, a Records or Trace rules window sort, an Output window write choice or a Slice dialog choice (those two with a project open), reaches `layout.nif` when agent control is at keep or
   write; at
   look or change it is for the session only. The windows' arrangement never reaches `layout.nif` from an agent.
   Messages and the session log still list each command. `core` brings a display's
   numbers within the
  ranges the controls and the settings file take (`bounded`: a NaN or an infinity, which
  the settings file has no literal for, ended the program) and takes a header field or
  sort key given twice once.
- No AI code, key or network access is in viewSEG itself.

### The command tool's schema

`remote/schema` makes the `command` tool's JSON Schema from `Command` at compile time: one
property per field of the variant (Nim keeps field names unique across its branches),
`kind` an enum of the names of the kinds offered, each property's description naming the
kinds that take it. A field's schema comes from its type through generic procs: integers
(the ids too), numbers, booleans, strings, enums by their names, sets and seqs as arrays,
objects as their fields. The decoder is made the same way, so a new field, or a new
command once it is put in `Offered`, needs no glue, and a field of a type those procs do
not know fails the build. Every kind is classed in `NeedOf` (`core/agentlevel`): a kind added to
`Command` (an export, editing headers in place) does not compile until it is classed there, on
purpose. The level itself is `AgentLevel` in `core/agentlevels`, so the settings and the state
  can hold it. The door admits by the live level. What it still refuses at every level is
  the two sets `FileRefusal` and `PreferenceRefusal` beside the table, and `Offered` is every
  kind outside both. A keep follows the level; a write stays in `FileRefusal` until a write
  can ask.
An object given in part changes only the fields given: a panel's display, display header,
view and trace filter are first taken from the panel, so `{"kind": "display", "panel": 1,
"display": {"mode": "density"}}` changes the mode alone. An unknown field, a wrong type or
an unknown name is refused, saying where; `apply` checks the rest as it does for the
windows. A number that is not one (NaN) is written as `null`, and `null` read as NaN.
