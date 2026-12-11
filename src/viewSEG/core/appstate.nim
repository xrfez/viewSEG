## `AppState`: one run's open files, panels, project and the rest, the types
## its fields need, and the lookups that read only those fields.

import std/[algorithm, hashes, math, monotimes, options, os, sequtils, sets, strutils, tables,
  times]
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
  coordreport, crsdef, crsrows,
  correlateread, cutgather, cutgatherjobs, diskio,
  edits, filejobs,
  filelist, filememory, filesystem, firstbreakjobs, firstbreaks, identity, inbox, inspector, jobs,
      join, joinedsurvey, layouts, leapfile, log,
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
import records/[jobcountread, jobqueries, schema, storeprotocol, storethread, travelnames]
import records/storeprotocol
import records/queries except JoinOutcome
from writeest import sizeWords
import command
import app/agentoptions
import app/browsedrop
import app/comparestate
import app/leaveask
import app/jobcountsstate
import app/reportruns
import app/shotcalls
import app/shottable
import app/defaultproject
import app/messagefile
import app/crsstate
import app/jobcountpoll
import app/jobcounttabs
import app/mapcounts
import app/mapfold
import app/[gathersources, gatheredits]
import app/[joinreports, listsync, projectdbs, recordspage, surveycount, surveygrids,
  surveywork]
import app/refindexask
import app/relaunch
import app/shotimport
import app/surveystate

type
  Notice* = object
    ## A brief notice: a background job ended (the frontend shows it for a
    ## moment; the log keeps it).
    severity*: Severity
    text*: string
    serial*: int ## counts up from 0, never reused

  SurveyOpen = enum soUnseen, soInitiallyBusy, soAdmitted, soRefused

  Pending = object
    ## An open or close job the state waits for.
    job: JobId = NoJob
    path: string
    session: Session           ## a closing file's session, kept until its close job ends
    panel: PanelId             ## an open: the panel it is shown in (`ckShowFile`); NoPanel: the main one
    gather: int                ## an open: the gather shown first (a file opened again: the one it showed)
    unwanted: bool             ## an open no longer wanted (another file was chosen): dropped when it comes
    surveyOpen: ref SurveyOpen ## shared by the probes of one Open request
    follow: bool               ## an open "Follow the latest" made: shown only when the file is whole
    quiet: bool                ## a close of a file the plot stepped away from: not logged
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

  Reopen = object
    ## A panel that showed a file another program changed: it shows the
    ## file again once the file stops changing.
    path: string
    panel: PanelId
    gather: int
    held: bool ## the derived view stays; the file is opened and correlated, not shown raw

  CorrelateHold = ref object
    ## One correlation, kept until its job has ended. A ref, not shared memory:
    ## `result.opened` is a `Session`, and a `Session` in shared memory is not traced.
    job: JobId = NoJob
    result: CorrelateResult
    origin: string ## the file on disk
    refId: string ## the reference it was made from
    gen: uint64 ## `correlateGen` when it was submitted; a newer one drops this result

  Linked = tuple[survey, selection, loading: int; active: GatherRef]
    ## what the hover's links and note were found from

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
    mapOnly: bool                       ## generated while restoring the map at open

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
    readOnly*: bool                 ## never set: a project that cannot be written is not opened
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
    surveyGrids: SurveyGrids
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
    stamped: bool               ## that identity was read: the one its session edits were made on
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
    rwLists   ## the station moves and trace rules (`writeLists`)
    rwGather  ## an edit made on a receiver gather, in its files (`gatheredits`)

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

  ShotLogWork = object
    job: JobId = NoJob
    sink: ShotLogSink
    name: string
    source: string
    map: ShotLogMap
    showMap: bool                    ## a menu import: the column map is shown before any plan or write
    answer: Option[ShotImportAnswer] ## the import's own answer to the missing-shots question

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
    survey: SurveyState
      ## the survey files loaded, the open files' positions, their loads, joins and the
      ## geometries jobs read (`core/app/surveystate`)
    map: MapState ## the map's view and hidden layers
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
    leaveAsk: LeaveAsk # the project change the user is asked about
    cutJob: JobId = NoJob
      ## the slice by shot log under way; `NoJob` for none
    gatherJob: JobId = NoJob
      ## the receiver gather being collected; `NoJob` for none
    gatherSources: GatherSources
      ## the source files of each receiver gather open, and what is remembered of each
    gatherEdits: GatherEdits ## the edits made on receiver gathers: history and the write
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
      ## a given-up close still to reopen; cleared by that reopen, an import that closed
      ## the store, or leaving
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
    spsRevision: int64 = -1
      ## the shot table's revision the last export was of; -1 before any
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
    autoMapOnly: bool
      ## the made O file being loaded, to be kept in the project; "" when none
    autoFor: seq[string]
      ## the X files the O file being loaded or waiting was made from
    oFailed: seq[string]
      ## the X files (`xIdentity`) whose O file could not be made this session: not made again
      ## by itself (an import tries again)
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
    project: ProjectState
      ## the project open, if any (`dir` "" for none)
    earlier: Table[string, seq[FileRecord]]
      ## per open file (by path): what is remembered about earlier outputs of
      ## its name, other files whose edits are not its own
    earlierSaid: HashSet[string]
      ## the keys of earlier outputs said in the log, once each
    crs: CrsState
    underlays: seq[UnderlayRow]
      ## the pictures under the map, the top one first (`ckUnderlay`)
    underlayNext: int ## the number the next picture gets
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
      ## the part of `treats` the store keeps (`stores`: the user's, and an agent's from keep up);
      ## one made at change is for the session only and never reaches the file's document
    treatsPending: Table[string, TreatAs]
      ## what a listing found for a file in a document the file's hash has not confirmed (it
      ## may be another content's), without the parts a command set: shown beneath what the
      ## commands set (`shownTreat`), but no job uses it (`treatInForce`)
    treatsOwn: Table[string, set[TreatPart]]
      ## the parts of a file's choice that a command set this session (`treatsTouched`)
    treatsOwnKept: Table[string, set[TreatPart]]
      ## those of them that a command whose choice is kept set (`stores`): only these override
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
    lists: ListSync ## the station moves and trace rules with the database (`app/listsync`)
    recordsWhy: string ## `ssUnavailable`: why
    recordsPath: string ## its file
    recordsHome: string ## the configuration folder `rememberFilesIn` was given
    userRecordsPath: string ## the user's own database (`records/records.vsdb`)
    recordsSaid: bool ## that what is remembered cannot be kept was said
    jobCountPoll: JobCountPoll ## the agent's read of the stored job counts
    mapCounts*: MapCounts ## the map's copy of stored station figures (`app/mapcounts`)
    mapFold*: MapFold ## the map's copy of the stored fold (`app/mapfold`)
    writeSaid: bool ## that a write failed was said (until a write is made)
    shotStoreJobs: seq[JobId]
      ## template totals of the shot table and clears of it still listed
      ## (`submitShotTotals`, `submitShotTableClear`); cancelled in `leaveProject`
      ## before the project is forgotten
    shotImport: ShotImport
      ## shot-log imports between their read and their merge into the shot table, with the
      ## question Remove or Keep (`core/app/shotimport`)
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
    openRefusal: string ## the status line when a project was not opened; "" otherwise
    openRefusals: int ## how often `openRefusal` was said, a repeat of the same words too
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
    refIndexAsk: RefIndexAsk
      ## a window's stores and generates in flight, and the last refused for its index
    compare: CompareState
    recordsPage: RecordsPage # core/app/recordspage: File memory's look at the database itself
    projectDbs: ProjectDbs # core/app/projectdbs: this computer's project databases, for their window
    jobCounts: JobCountsState ## the job counts' shared preview (D326)
    reportRuns: ReportRuns ## the folder reports' latest runs (core/reportrun)
    shotTable: ShotTable # core/app/shottable: the shot table's view, its load and edit history
    projectGap: ProjectGap ## the default project, and what waits while no project is open
    relaunch: Relaunch ## a project change as a new start of the program, once asked for
    browseDrop: BrowseDrop ## a dropped path being classified before it replaces Files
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
    messageFile: MessageFile ## this run's messages in the project's Logs folder
    configDir: string ## where the settings and layouts are saved; "" for nowhere
    keepsSettings: bool ## the settings are saved there; false: their file is left alone
    savedLayouts: seq[SavedLayout] ## the layouts saved by name this run, kept in the list
    themeNames: seq[string] ## the theme files the frontend found (`offerThemes`)
    defaults: Settings ## what a reset goes back to
    settingsRev: int ## bumped on every change of `settings`
    kept: Settings ## window changes and keep-level map filters, report options and noise options
    keptRev: int ## bumped on every change of `kept`
    savedRev: int ## the revision of `kept` saved last
    changedAt: MonoTime ## when `kept` last changed
    listedBy: CommandOrigin
      ## who asked for the listing: its folder goes to the recent ones kept
    openedBy: Table[string, CommandOrigin]
      ## per file open: who asked for it (a reopen after it changed is theirs)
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
    follow: ShotFollow ## the shot table's index and its last answer
    shotRows: ShotRows ## the rows chosen in the shot table (`ckSelectShotRows`)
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
    shotLogsRev: int ## bumps when the shot table's view changes or goes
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


func shownFile*(state: AppState; panelIndex: int): int =
  ## The index in `sessions` of the file `panels[panelIndex]` shows; -1 for
  ## none.
  template p: untyped = state.panels[panelIndex]
  result = -1
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    for i, s in state.sessions:
      if s.id == p.layers[0].source.file: return i

func inProject*(state: AppState): bool {.inline.} =
  ## Whether a project is open.
  state.project.dir.len > 0

func findTrace*(state: AppState; trace: int): int {.raises: [].}

func findPanel*(state: AppState; id: PanelId): int =
  ## The index of panel `id` in `panels`; -1 when there is none.
  for i, p in state.panels:
    if p.id == id: return i
  -1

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

type
  SurveyOpenAlias = SurveyOpen
  PendingAlias = Pending
  ReopenAlias = Reopen
  CorrelateHoldAlias = CorrelateHold
  LinkedAlias = Linked
  AutoOPlanAlias = AutoOPlan
  AskedAlias = Asked
  LiveKeyAlias = LiveKey
  RememberedAlias = Remembered
  BoundAlias = Bound
  RecWriteKindAlias = RecWriteKind
  RecWriteAlias = RecWrite
  BreakViewAlias = BreakView
  AroundCacheAlias = AroundCache
  BreakFilterFindAlias = BreakFilterFind
  ShotLogWorkAlias = ShotLogWork
  DerivedReceiversAlias = DerivedReceivers
  DerivedEntryAlias = DerivedEntry
  SaveTrackAlias = SaveTrack
  OverlayAlias[T] = Overlay[T]
  CatalogHoldAlias[T] = CatalogHold[T]
  KeptUndoKindAlias = KeptUndoKind
  KeptStepAlias = KeptStep

const
  soUnseenReal = soUnseen
  soInitiallyBusyReal = soInitiallyBusy
  soAdmittedReal = soAdmitted
  soRefusedReal = soRefused
  rwEditsReal = rwEdits
  rwMakeReal = rwMake
  rwRemakeReal = rwRemake
  rwTreatReal = rwTreat
  rwOtherReal = rwOther
  rwChangedReal = rwChanged
  rwJoinReal = rwJoin
  rwListsReal = rwLists
  rwGatherReal = rwGather
  kuMovesReal = kuMoves
  kuRulesReal = kuRules
  kuRolesReal = kuRoles

template openAggregate*(access: untyped) =
  ## Injects the private types and enum values into the caller and runs `access`
  ## on each object type whose fields stay private.
  access(Pending)
  access(Reopen)
  access(CorrelateHold)
  access(AutoOPlan)
  access(Asked)
  access(LiveKey)
  access(Remembered)
  access(Bound)
  access(RecWrite)
  access(BreakView)
  access(AroundCache)
  access(BreakFilterFind)
  access(ShotLogWork)
  access(DerivedReceivers)
  access(DerivedEntry)
  access(SaveTrack)
  access(Overlay)
  access(CatalogHold)
  access(KeptStep)
  type SurveyOpen {.inject.} = SurveyOpenAlias
  type Pending {.inject.} = PendingAlias
  type Reopen {.inject.} = ReopenAlias
  type CorrelateHold {.inject.} = CorrelateHoldAlias
  type Linked {.inject.} = LinkedAlias
  type AutoOPlan {.inject.} = AutoOPlanAlias
  type Asked {.inject.} = AskedAlias
  type LiveKey {.inject.} = LiveKeyAlias
  type Remembered {.inject.} = RememberedAlias
  type Bound {.inject.} = BoundAlias
  type RecWriteKind {.inject.} = RecWriteKindAlias
  type RecWrite {.inject.} = RecWriteAlias
  type BreakView {.inject.} = BreakViewAlias
  type AroundCache {.inject.} = AroundCacheAlias
  type BreakFilterFind {.inject.} = BreakFilterFindAlias
  type ShotLogWork {.inject.} = ShotLogWorkAlias
  type DerivedReceivers {.inject.} = DerivedReceiversAlias
  type DerivedEntry {.inject.} = DerivedEntryAlias
  type SaveTrack {.inject.} = SaveTrackAlias
  type Overlay[T] {.inject.} = OverlayAlias[T]
  type CatalogHold[T] {.inject.} = CatalogHoldAlias[T]
  type KeptUndoKind {.inject.} = KeptUndoKindAlias
  type KeptStep {.inject.} = KeptStepAlias
  const soUnseen {.inject.} = soUnseenReal
  const soInitiallyBusy {.inject.} = soInitiallyBusyReal
  const soAdmitted {.inject.} = soAdmittedReal
  const soRefused {.inject.} = soRefusedReal
  const rwEdits {.inject.} = rwEditsReal
  const rwMake {.inject.} = rwMakeReal
  const rwRemake {.inject.} = rwRemakeReal
  const rwTreat {.inject.} = rwTreatReal
  const rwOther {.inject.} = rwOtherReal
  const rwChanged {.inject.} = rwChangedReal
  const rwJoin {.inject.} = rwJoinReal
  const rwLists {.inject.} = rwListsReal
  const rwGather {.inject.} = rwGatherReal
  const kuMoves {.inject.} = kuMovesReal
  const kuRules {.inject.} = kuRulesReal
  const kuRoles {.inject.} = kuRolesReal
